import CoreLocation
import Foundation
import Observation

@Observable
@MainActor
final class RideEngine {
    enum POIPrefetchState {
        case idle
        case prefetching
        case ready(URL)
        case failed(String)
    }

    private(set) var poiStates: [String: POIPrefetchState] = [:]
    private(set) var currentlyPlayingPOIId: String?
    var chattiness: Chattiness = .normal

    private let pois: [POI]
    private let scriptClient: any ScriptGenerating
    private let ttsClient: any SpeechSynthesizing
    private let cache: NarrationCache
    private let audioController: AudioSessionController
    private let historyStore: PlaybackHistoryStore

    private var prefetchTasks: [String: Task<Void, Never>] = [:]
    private var recentLocations: [CLLocation] = []
    private var nearbyPOIs: Set<String> = []
    private var lastPlaybackTime: Date?

    private let approachRadiusM: Double = 350
    private let globalCooldownSec: TimeInterval = 180          // 3 min
    private let perPOICooldownSec: TimeInterval = 7 * 24 * 3600 // 7 days
    private let recentCapacity = 5

    init(
        pois: [POI],
        scriptClient: any ScriptGenerating,
        ttsClient: any SpeechSynthesizing,
        cache: NarrationCache = .shared,
        audioController: AudioSessionController,
        historyStore: PlaybackHistoryStore
    ) {
        self.pois = pois
        self.scriptClient = scriptClient
        self.ttsClient = ttsClient
        self.cache = cache
        self.audioController = audioController
        self.historyStore = historyStore

        for poi in pois {
            poiStates[poi.id] = cache.cachedURL(for: poi).map { .ready($0) } ?? .idle
        }
    }

    // MARK: - Location

    func handleLocation(_ location: CLLocation) {
        recentLocations.append(location)
        if recentLocations.count > recentCapacity { recentLocations.removeFirst() }

        for poi in pois {
            let poiLoc = CLLocation(latitude: poi.lat, longitude: poi.lon)
            let dist = location.distance(from: poiLoc)

            // Approach → kick prefetch
            if dist <= approachRadiusM, case .idle = poiStates[poi.id] ?? .idle {
                if isApproaching(to: poi, from: location, currentDist: dist) {
                    DebugLog.shared.log("RideEngine: approaching \(poi.name) (\(Int(dist))m) — prefetch")
                    kick(poi)
                }
            }

            // Trigger zone — attempt once per entry
            if dist <= poi.triggerRadiusM, case .ready(let url) = poiStates[poi.id] {
                if nearbyPOIs.insert(poi.id).inserted {
                    tryTrigger(poi: poi, url: url)
                }
            } else if dist > poi.triggerRadiusM {
                nearbyPOIs.remove(poi.id)
            }
        }
    }

    // MARK: - Debug actions

    func forcePrefetch(_ poi: POI) {
        DebugLog.shared.log("RideEngine: force-prefetch \(poi.name)")
        kick(poi)
    }

    func forcePlay(_ poi: POI) {
        guard case .ready(let url) = poiStates[poi.id] else {
            DebugLog.shared.log("RideEngine: force-play \(poi.name) — not cached")
            return
        }
        if audioController.isPlaying { audioController.stop() }
        currentlyPlayingPOIId = nil
        DebugLog.shared.log("RideEngine: force-play \(poi.name) (bypassing cooldowns)")
        trigger(poi: poi, url: url)
    }

    func resetPOI(_ poi: POI) {
        prefetchTasks[poi.id]?.cancel()
        prefetchTasks.removeValue(forKey: poi.id)
        poiStates[poi.id] = .idle
        DebugLog.shared.log("RideEngine: reset \(poi.name)")
    }

    // MARK: - Trigger + Cooldowns

    private func tryTrigger(poi: POI, url: URL) {
        DebugLog.shared.log("RideEngine: \(poi.name) in trigger zone (\(Int(poi.triggerRadiusM))m)")

        guard currentlyPlayingPOIId == nil else {
            DebugLog.shared.log("RideEngine: \(poi.name) — blocked, already playing")
            return
        }
        guard chattiness.allows(priority: poi.effectivePriority) else {
            DebugLog.shared.log("RideEngine: \(poi.name) — P\(poi.effectivePriority) below \(chattiness.label) threshold")
            return
        }
        if let last = lastPlaybackTime {
            let remaining = globalCooldownSec - Date().timeIntervalSince(last)
            guard remaining <= 0 else {
                DebugLog.shared.log("RideEngine: \(poi.name) — global cooldown \(Int(remaining))s left")
                return
            }
        }
        if let last = historyStore.lastPlayed(poiId: poi.id) {
            let remaining = perPOICooldownSec - Date().timeIntervalSince(last)
            guard remaining <= 0 else {
                DebugLog.shared.log("RideEngine: \(poi.name) — POI cooldown \(Int(remaining / 3600))h left")
                return
            }
        }
        trigger(poi: poi, url: url)
    }

    private func trigger(poi: POI, url: URL) {
        currentlyPlayingPOIId = poi.id
        lastPlaybackTime = Date()
        historyStore.record(poiId: poi.id)
        DebugLog.shared.log("RideEngine: ▶ \(poi.name)")

        audioController.onPlaybackFinished = { [weak self] in
            guard let self else { return }
            self.currentlyPlayingPOIId = nil
            DebugLog.shared.log("RideEngine: ▶ done")
        }
        audioController.play(url: url, label: poi.name)
    }

    // MARK: - Prefetch

    private func kick(_ poi: POI) {
        if let url = cache.cachedURL(for: poi) {
            poiStates[poi.id] = .ready(url)
            DebugLog.shared.log("RideEngine: \(poi.name) already cached — skip")
            return
        }
        guard prefetchTasks[poi.id] == nil else { return }

        poiStates[poi.id] = .prefetching

        prefetchTasks[poi.id] = Task { [weak self] in
            guard let self else { return }
            let t0 = Date()
            do {
                DebugLog.shared.log("RideEngine: generating script — \(poi.name)")
                let script = try await scriptClient.generateScript(for: poi)
                DebugLog.shared.log("RideEngine: script \(script.count) chars — synthesizing")

                let audio = try await ttsClient.synthesize(text: script)
                DebugLog.shared.log("RideEngine: audio \(audio.count / 1024) KB — saving")

                try cache.save(audio, for: poi)
                let elapsed = String(format: "%.1f", Date().timeIntervalSince(t0))
                DebugLog.shared.log("RideEngine: \(poi.name) cached in \(elapsed)s ✓")
                poiStates[poi.id] = .ready(cache.fileURL(for: poi))
            } catch {
                DebugLog.shared.log("RideEngine: prefetch failed — \(error.localizedDescription)")
                poiStates[poi.id] = .failed(error.localizedDescription)
            }
            prefetchTasks.removeValue(forKey: poi.id)
        }
    }

    // MARK: - Approach Detection

    private func isApproaching(to poi: POI, from loc: CLLocation, currentDist: Double) -> Bool {
        if loc.course >= 0, loc.courseAccuracy >= 0 {
            let b = bearing(to: poi, from: loc)
            if abs(angleDiff(loc.course, b)) <= 60 { return true }
        }
        if recentLocations.count >= 2 {
            let poiLoc = CLLocation(latitude: poi.lat, longitude: poi.lon)
            let prev = recentLocations[recentLocations.count - 2].distance(from: poiLoc)
            if currentDist < prev - 5 { return true }
        }
        return false
    }

    // MARK: - Geometry

    private func bearing(to poi: POI, from loc: CLLocation) -> Double {
        let φ1 = loc.coordinate.latitude * .pi / 180
        let φ2 = poi.lat * .pi / 180
        let Δλ = (poi.lon - loc.coordinate.longitude) * .pi / 180
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    private func angleDiff(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}

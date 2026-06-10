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
    private(set) var currentNarrationTitle: String?
    private(set) var isTestRunning = false
    var chattiness: Chattiness = .normal

    /// Title while a narration plays, nil when it ends. Used to drive the Live Activity.
    var onNarrationChange: ((String?) -> Void)?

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

        if isDynamicRiding { dynamicTick(location) }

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
        currentNarrationTitle = poi.name
        lastPlaybackTime = Date()
        historyStore.record(poiId: poi.id)
        DebugLog.shared.log("RideEngine: ▶ \(poi.name)")
        onNarrationChange?(poi.name)

        audioController.onPlaybackFinished = { [weak self] in
            guard let self else { return }
            self.currentlyPlayingPOIId = nil
            self.currentNarrationTitle = nil
            self.onNarrationChange?(nil)
            DebugLog.shared.log("RideEngine: ▶ done")
        }
        audioController.play(url: url, label: poi.name)
    }

    // MARK: - Dynamic ride (on-the-fly narration)

    private(set) var isDynamicRiding = false
    private var welcomeInFlight = false
    private var scoutTask: Task<Void, Never>?
    private var scouted: (url: URL, place: String, target: CLLocation, readyAt: Date)?
    private var mentionedPlaces: [String] = []
    private var dynamicPlayCount = 0

    /// Min gap between dynamic narrations; scouting starts ~2 min before the gap closes.
    private var dynamicIntervalSec: TimeInterval {
        switch chattiness {
        case .rare: 540
        case .normal: 360
        case .chatty: 210
        }
    }

    /// The first narration after the welcome comes fast so the ride doesn't feel dead;
    /// after that it settles into the chattiness cadence.
    private var pacingInterval: TimeInterval {
        dynamicPlayCount == 0 ? 75 : dynamicIntervalSec
    }

    func startDynamicRide() {
        guard !isDynamicRiding else { return }
        isDynamicRiding = true
        mentionedPlaces = []
        dynamicPlayCount = 0
        DebugLog.shared.log("RideEngine: dynamic ride on — welcoming")
        playWelcome()
    }

    func stopDynamicRide() {
        isDynamicRiding = false
        welcomeInFlight = false
        scoutTask?.cancel()
        scoutTask = nil
        discardScouted(reason: nil)
    }

    private func discardScouted(reason: String?) {
        if let s = scouted {
            try? FileManager.default.removeItem(at: s.url)
            if let reason { DebugLog.shared.log("RideEngine: scout discarded — \(reason)") }
        }
        scouted = nil
    }

    private var timeSinceLastPlayback: TimeInterval {
        guard let last = lastPlaybackTime else { return .greatestFiniteMagnitude }
        return Date().timeIntervalSince(last)
    }

    private func dynamicTick(_ location: CLLocation) {
        guard !welcomeInFlight else { return }

        if let s = scouted {
            if Date().timeIntervalSince(s.readyAt) > 360 {
                discardScouted(reason: "stale, rider likely turned")
            } else if location.distance(from: s.target) <= 250,
                      currentlyPlayingPOIId == nil,
                      timeSinceLastPlayback >= pacingInterval {
                playScouted(s)
            }
        } else if scoutTask == nil,
                  location.course >= 0,
                  location.speed > 1.5,
                  timeSinceLastPlayback >= pacingInterval - 120 {
            kickScout(from: location)
        }
    }

    private func playWelcome() {
        welcomeInFlight = true
        onNeedsLocation?({ [weak self] location in
            guard let self, self.isDynamicRiding else { return }
            Task { [weak self] in
                guard let self else { return }
                do {
                    let place: String
                    if let location {
                        place = await self.reverseGeocode(location)
                    } else {
                        place = "the city"
                    }
                    DebugLog.shared.log("RideEngine: welcome — from \(place)")
                    let track = await self.fetchNowPlaying()
                    let script = try await self.scriptClient.generateWelcome(place: place, nowPlaying: track)
                    DebugLog.shared.log("script ▸ \(script)")
                    let audio = try await self.ttsClient.synthesize(text: script)

                    let url = FileManager.default.temporaryDirectory
                        .appending(path: "ridecast-welcome-\(UUID().uuidString).mp3")
                    try audio.write(to: url, options: .atomic)

                    guard self.isDynamicRiding, self.currentlyPlayingPOIId == nil else {
                        try? FileManager.default.removeItem(at: url)
                        self.welcomeInFlight = false
                        return
                    }
                    self.mentionedPlaces.append(place)
                    self.currentlyPlayingPOIId = "__welcome__"
                    self.currentNarrationTitle = "Tonight's ride"
                    self.lastPlaybackTime = Date()
                    self.onNarrationChange?("Tonight's ride")
                    self.audioController.onPlaybackFinished = { [weak self] in
                        guard let self else { return }
                        self.currentlyPlayingPOIId = nil
                        self.currentNarrationTitle = nil
                        self.onNarrationChange?(nil)
                        self.welcomeInFlight = false
                        try? FileManager.default.removeItem(at: url)
                        DebugLog.shared.log("RideEngine: welcome ▶ done")
                    }
                    self.audioController.play(url: url, label: "Welcome")
                } catch {
                    DebugLog.shared.log("RideEngine: welcome failed — \(error.localizedDescription)")
                    self.welcomeInFlight = false
                }
            }
        })
    }

    private func kickScout(from location: CLLocation) {
        let course = location.course
        let aheadM = min(max(location.speed * 75, 250), 700)
        let target = project(from: location, bearing: course, distance: aheadM)
        let heading = cardinal(course)

        scoutTask = Task { [weak self] in
            guard let self else { return }
            do {
                let here = await self.reverseGeocode(location)
                let there = await self.reverseGeocode(target)
                DebugLog.shared.log("RideEngine: scouting \(there) (\(Int(aheadM))m \(heading) of \(here))")

                let track = await self.fetchNowPlaying()
                let script = try await self.scriptClient.generateOnTheFly(
                    heading: heading,
                    currentStreet: here,
                    targetPlace: there,
                    alreadyMentioned: self.mentionedPlaces,
                    nowPlaying: track
                )
                DebugLog.shared.log("script ▸ \(script)")
                let audio = try await self.ttsClient.synthesize(text: script)

                let url = FileManager.default.temporaryDirectory
                    .appending(path: "ridecast-scout-\(UUID().uuidString).mp3")
                try audio.write(to: url, options: .atomic)

                guard self.isDynamicRiding else {
                    try? FileManager.default.removeItem(at: url)
                    self.scoutTask = nil
                    return
                }
                self.scouted = (url, there, target, Date())
                DebugLog.shared.log("RideEngine: scout ready — \(there), will narrate when close")
            } catch {
                DebugLog.shared.log("RideEngine: scout failed — \(error.localizedDescription)")
            }
            self.scoutTask = nil
        }
    }

    private func playScouted(_ s: (url: URL, place: String, target: CLLocation, readyAt: Date)) {
        scouted = nil
        dynamicPlayCount += 1
        mentionedPlaces.append(s.place)
        currentlyPlayingPOIId = "__scout__"
        currentNarrationTitle = s.place
        lastPlaybackTime = Date()
        DebugLog.shared.log("RideEngine: ▶ scout — \(s.place)")
        onNarrationChange?(s.place)

        let url = s.url
        audioController.onPlaybackFinished = { [weak self] in
            guard let self else { return }
            self.currentlyPlayingPOIId = nil
            self.currentNarrationTitle = nil
            self.onNarrationChange?(nil)
            try? FileManager.default.removeItem(at: url)
            DebugLog.shared.log("RideEngine: scout ▶ done")
        }
        audioController.play(url: url, label: s.place)
    }

    private func project(from loc: CLLocation, bearing: Double, distance: Double) -> CLLocation {
        let rad = bearing * .pi / 180
        let dLat = distance * cos(rad) / 111_320
        let dLon = distance * sin(rad) / (111_320 * cos(loc.coordinate.latitude * .pi / 180))
        return CLLocation(
            latitude: loc.coordinate.latitude + dLat,
            longitude: loc.coordinate.longitude + dLon
        )
    }

    private func cardinal(_ degrees: Double) -> String {
        let dirs = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        let idx = Int(((degrees + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
        return dirs[max(0, min(7, idx))]
    }

    // MARK: - Ad-hoc "narrate here" test

    func narrateSurroundings() {
        guard !isTestRunning, currentlyPlayingPOIId == nil else {
            DebugLog.shared.log("RideEngine: test skipped — already busy")
            return
        }
        isTestRunning = true
        DebugLog.shared.log("RideEngine: ── narrate-surroundings test ──")

        onNeedsLocation?({ [weak self] location in
            guard let self else { return }
            guard let location else {
                DebugLog.shared.log("RideEngine: test — no location available")
                self.isTestRunning = false
                return
            }
            self.runSurroundingsTest(at: location)
        })
    }

    /// Set by AppState: hands back a one-shot location (or nil).
    var onNeedsLocation: ((@escaping (CLLocation?) -> Void) -> Void)?

    /// Set by AppState: returns "Track — Artist" if Spotify is playing, else nil.
    var nowPlayingProvider: (() async -> String?)?

    private func fetchNowPlaying() async -> String? {
        let track = await nowPlayingProvider?() ?? nil
        if let track { DebugLog.shared.log("RideEngine: now playing — \(track)") }
        return track
    }

    private func runSurroundingsTest(at location: CLLocation) {
        Task { [weak self] in
            guard let self else { return }
            let t0 = Date()
            do {
                let place = await reverseGeocode(location)
                DebugLog.shared.log("RideEngine: test — place = \(place), generating")

                let track = await fetchNowPlaying()
                let script = try await scriptClient.generateAmbient(place: place, nowPlaying: track)
                DebugLog.shared.log("script ▸ \(script)")
                DebugLog.shared.log("RideEngine: test — script \(script.count) chars, synthesizing")

                let audio = try await ttsClient.synthesize(text: script)
                DebugLog.shared.log("RideEngine: test — audio \(audio.count / 1024) KB")

                let url = FileManager.default.temporaryDirectory
                    .appending(path: "ridecast-test-\(UUID().uuidString).mp3")
                try audio.write(to: url, options: .atomic)

                let elapsed = String(format: "%.1f", Date().timeIntervalSince(t0))
                DebugLog.shared.log("RideEngine: test — ready in \(elapsed)s ▶")

                currentlyPlayingPOIId = "__test__"
                currentNarrationTitle = place
                onNarrationChange?(place)
                audioController.onPlaybackFinished = { [weak self] in
                    guard let self else { return }
                    self.currentlyPlayingPOIId = nil
                    self.currentNarrationTitle = nil
                    self.onNarrationChange?(nil)
                    self.isTestRunning = false
                    try? FileManager.default.removeItem(at: url)
                    DebugLog.shared.log("RideEngine: test ▶ done")
                }
                audioController.play(url: url, label: "Test — \(place)")
            } catch {
                DebugLog.shared.log("RideEngine: test failed — \(error.localizedDescription)")
                isTestRunning = false
            }
        }
    }

    private func reverseGeocode(_ loc: CLLocation) async -> String {
        let geocoder = CLGeocoder()
        let marks = try? await geocoder.reverseGeocodeLocation(loc)
        guard let pm = marks?.first else { return "this spot" }

        // Prefer a named landmark (areasOfInterest) — that's the concrete hook.
        if let landmark = pm.areasOfInterest?.first {
            if let hood = pm.subLocality ?? pm.locality {
                return "\(landmark), in \(hood)"
            }
            return landmark
        }
        let parts = [pm.thoroughfare, pm.subLocality ?? pm.locality].compactMap { $0 }
        return parts.isEmpty ? "this spot" : parts.joined(separator: ", ")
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

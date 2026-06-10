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

    /// The story currently being told, with the place it's about. Drives the in-app
    /// "story bloom" hero moment (the card + map recenter). Set whenever a narration
    /// starts, cleared when it ends. Carries the coordinate `currentNarrationTitle` can't.
    struct ActiveStory: Identifiable, Equatable, Sendable {
        let id = UUID()
        let place: String
        let coordinate: Coord?
    }
    private(set) var currentStory: ActiveStory?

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

        updateMotion(location)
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
        currentStory = ActiveStory(place: poi.name, coordinate: Coord(lat: poi.lat, lon: poi.lon))
        lastPlaybackTime = Date()
        historyStore.record(poiId: poi.id)
        DebugLog.shared.log("RideEngine: ▶ \(poi.name)")
        onNarrationChange?(poi.name)
        emitPin(
            coord: CLLocationCoordinate2D(latitude: poi.lat, longitude: poi.lon),
            place: poi.name, fact: poi.facts.joined(separator: " "), song: nil
        )

        audioController.onPlaybackFinished = { [weak self] in
            guard let self else { return }
            self.currentlyPlayingPOIId = nil
            self.currentNarrationTitle = nil
            self.currentStory = nil
            self.onNarrationChange?(nil)
            // Burn the cached audio after one listen — next time (post-cooldown) the
            // script regenerates with a different angle instead of replaying a rerun.
            try? FileManager.default.removeItem(at: self.cache.fileURL(for: poi))
            self.poiStates[poi.id] = .idle
            DebugLog.shared.log("RideEngine: ▶ done — cache burned for \(poi.name)")
        }
        audioController.play(url: url, label: poi.name)
    }

    // MARK: - Dynamic ride (on-the-fly narration)

    enum TravelMode: Sendable {
        case walking, cycling, driving
        var noun: String {
            switch self { case .walking: "walk"; case .cycling: "ride"; case .driving: "drive" }
        }
        var verb: String {
            switch self { case .walking: "walking"; case .cycling: "riding"; case .driving: "driving" }
        }
        var label: String {
            switch self { case .walking: "Walking"; case .cycling: "Riding"; case .driving: "Driving" }
        }
    }

    private(set) var travelMode: TravelMode = .cycling
    private var smoothedSpeed: Double = 0  // m/s, EMA

    private(set) var isDynamicRiding = false
    private var welcomeInFlight = false
    private var genTask: Task<Void, Never>?
    private var mentionedPlaces: [String] = []
    private var dynamicPlayCount = 0
    private var lastPlaybackLocation: CLLocation?

    /// Min gap between dynamic narrations.
    private var dynamicIntervalSec: TimeInterval {
        switch chattiness {
        case .rare: 360    // 6 min
        case .normal: 240  // 4 min
        case .chatty: 135  // ~2.25 min
        }
    }

    /// Distance the rider must cover since the last narration before another fires —
    /// keeps the talk tied to new scenery, scaled to how fast they're moving.
    private var minMoveMeters: Double {
        switch travelMode {
        case .walking: 130
        case .cycling: 320
        case .driving: 1100
        }
    }

    /// Three-tier classification with hysteresis bands so it doesn't flap at boundaries.
    private func updateMotion(_ location: CLLocation) {
        let s = max(location.speed, 0)
        smoothedSpeed = smoothedSpeed == 0 ? s : smoothedSpeed * 0.6 + s * 0.4

        switch travelMode {
        case .walking:
            if smoothedSpeed > 9.0 { travelMode = .driving }
            else if smoothedSpeed > 3.2 { travelMode = .cycling }
        case .cycling:
            if smoothedSpeed > 9.0 { travelMode = .driving }
            else if smoothedSpeed < 1.8 { travelMode = .walking }
        case .driving:
            if smoothedSpeed < 1.8 { travelMode = .walking }
            else if smoothedSpeed < 6.0 { travelMode = .cycling }
        }
    }

    private func movedEnough(_ location: CLLocation) -> Bool {
        guard let last = lastPlaybackLocation else { return true }
        return location.distance(from: last) >= minMoveMeters
    }

    /// The first narration after the welcome comes fast so the ride doesn't feel dead;
    /// after that it settles into the chattiness cadence.
    private var pacingInterval: TimeInterval {
        dynamicPlayCount == 0 ? 50 : dynamicIntervalSec
    }

    func startDynamicRide() {
        guard !isDynamicRiding else { return }
        isDynamicRiding = true
        mentionedPlaces = []
        dynamicPlayCount = 0
        lastPlaybackLocation = nil
        DebugLog.shared.log("RideEngine: dynamic \(travelMode.noun) on — welcoming")
        playWelcome()
    }

    func stopDynamicRide() {
        isDynamicRiding = false
        welcomeInFlight = false
        genTask?.cancel()
        genTask = nil
    }

    private var timeSinceLastPlayback: TimeInterval {
        guard let last = lastPlaybackTime else { return .greatestFiniteMagnitude }
        return Date().timeIntervalSince(last)
    }

    private func dynamicTick(_ location: CLLocation) {
        guard !welcomeInFlight,
              genTask == nil,
              currentlyPlayingPOIId == nil,
              smoothedSpeed > 0.6,                  // moving (catches a walk)
              timeSinceLastPlayback >= pacingInterval,
              movedEnough(location)                 // new scenery since last time
        else { return }
        generateRolling(at: location)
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
                    let script = try await self.scriptClient.generateWelcome(place: place, activity: self.travelMode.noun, nowPlaying: track)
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
                    self.currentNarrationTitle = "Today's \(self.travelMode.noun)"
                    self.currentStory = ActiveStory(place: place, coordinate: location.map { Coord($0.coordinate) })
                    self.lastPlaybackTime = Date()
                    self.lastPlaybackLocation = location
                    if let loc = location {
                        self.emitPin(coord: loc.coordinate, place: place, fact: Self.cleanFact(script), song: track)
                    }
                    self.onNarrationChange?("Tonight's ride")
                    self.audioController.onPlaybackFinished = { [weak self] in
                        guard let self else { return }
                        self.currentlyPlayingPOIId = nil
                        self.currentNarrationTitle = nil
                        self.currentStory = nil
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

    /// Generate a present-tense note about where the rider is *now* and play it as soon
    /// as it's ready (~8 s later). No projecting ahead — that caused stale "you're approaching
    /// X" claims after the rider had already passed X.
    private func generateRolling(at location: CLLocation) {
        let heading = location.course >= 0 ? cardinal(location.course) : "along"
        let mode = travelMode
        genTask = Task { [weak self] in
            guard let self else { return }
            do {
                let area = await self.reverseGeocode(location)
                DebugLog.shared.log("RideEngine: \(mode.verb) — \(area) (\(heading))")

                let track = await self.fetchNowPlaying()
                let prior = self.priorStoriesProvider?(location.coordinate).first
                let covered = self.priorFactsProvider?(location.coordinate) ?? []
                let unexplored = (self.dynamicPlayCount % 3 == 2) ? self.unexploredDirProvider?(location.coordinate) ?? nil : nil
                let script = try await self.scriptClient.generateOnTheFly(
                    heading: heading,
                    area: area,
                    activity: mode.noun,
                    motion: mode.verb,
                    alreadyMentioned: self.mentionedPlaces,
                    previouslyCovered: covered,
                    nowPlaying: track,
                    priorVisit: prior,
                    unexploredDir: unexplored
                )
                DebugLog.shared.log("script ▸ \(script)")
                let audio = try await self.ttsClient.synthesize(text: script)

                let url = FileManager.default.temporaryDirectory
                    .appending(path: "ridecast-rolling-\(UUID().uuidString).mp3")
                try audio.write(to: url, options: .atomic)

                guard self.isDynamicRiding, self.currentlyPlayingPOIId == nil else {
                    try? FileManager.default.removeItem(at: url)
                    self.genTask = nil
                    return
                }
                self.dynamicPlayCount += 1
                self.mentionedPlaces.append(area)
                self.currentlyPlayingPOIId = "__rolling__"
                self.currentNarrationTitle = area
                self.currentStory = ActiveStory(place: area, coordinate: Coord(location.coordinate))
                self.lastPlaybackTime = Date()
                self.lastPlaybackLocation = location
                self.emitPin(coord: location.coordinate, place: area, fact: Self.cleanFact(script), song: track)
                DebugLog.shared.log("RideEngine: ▶ \(area)")
                self.onNarrationChange?(area)
                self.audioController.onPlaybackFinished = { [weak self] in
                    guard let self else { return }
                    self.currentlyPlayingPOIId = nil
                    self.currentNarrationTitle = nil
                    self.currentStory = nil
                    self.onNarrationChange?(nil)
                    try? FileManager.default.removeItem(at: url)
                    DebugLog.shared.log("RideEngine: ▶ done")
                }
                self.audioController.play(url: url, label: area)
            } catch {
                DebugLog.shared.log("RideEngine: rolling failed — \(error.localizedDescription)")
            }
            self.genTask = nil
        }
    }

    private func cardinal(_ degrees: Double) -> String {
        let dirs = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        let idx = Int(((degrees + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
        return dirs[max(0, min(7, idx))]
    }

    /// Strip ElevenLabs performance cues like [warmly] so the stored/displayed fact reads clean.
    static func cleanFact(_ s: String) -> String {
        s.replacingOccurrences(of: "\\[[^\\]]+\\]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Night receipt (sign-off when the ride ends)

    /// The night's numbers, captured at ride end before the journey is torn down.
    struct RideSummary: Sendable {
        let mode: String        // "walk" / "ride" / "drive"
        let start: Date
        let end: Date
        let distanceM: Double
        let places: [String]
        let kcal: Int
    }

    /// One last narration after End — the ride read back as a memory, not a stat sheet.
    func playSignOff(_ summary: RideSummary) {
        if audioController.isPlaying { audioController.stop() }
        currentlyPlayingPOIId = "__signoff__"
        let noun = summary.mode
        let distanceKm = String(format: "%.1f", summary.distanceM / 1000)
        let minutes = max(1, Int(summary.end.timeIntervalSince(summary.start) / 60))

        Task { [weak self] in
            guard let self else { return }
            do {
                let script = try await self.scriptClient.generateSignOff(
                    activity: noun, distanceKm: distanceKm, minutes: minutes,
                    places: summary.places, kcal: summary.kcal
                )
                DebugLog.shared.log("script ▸ \(script)")
                let audio = try await self.ttsClient.synthesize(text: script)

                let url = FileManager.default.temporaryDirectory
                    .appending(path: "ridecast-signoff-\(UUID().uuidString).mp3")
                try audio.write(to: url, options: .atomic)

                // A new ride may have started while we were generating — stand down.
                guard self.currentlyPlayingPOIId == "__signoff__" else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                self.currentNarrationTitle = "Tonight's \(noun)"
                self.currentStory = ActiveStory(place: "Tonight's \(noun)", coordinate: nil)
                self.audioController.onPlaybackFinished = { [weak self] in
                    guard let self else { return }
                    self.currentlyPlayingPOIId = nil
                    self.currentNarrationTitle = nil
                    self.currentStory = nil
                    try? FileManager.default.removeItem(at: url)
                    DebugLog.shared.log("RideEngine: sign-off ▶ done")
                }
                self.audioController.play(url: url, label: "Sign-off")
            } catch {
                DebugLog.shared.log("RideEngine: sign-off failed — \(error.localizedDescription)")
                if self.currentlyPlayingPOIId == "__signoff__" { self.currentlyPlayingPOIId = nil }
            }
        }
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

    /// Recording + map memory hooks (set by AppState → JourneyStore).
    var onNarrationRecorded: ((FactPin) -> Void)?
    var priorStoriesProvider: ((CLLocationCoordinate2D) -> [String])?
    /// "Place: fact" snippets already told near a spot on past trips — fed to the
    /// generator as a do-not-repeat list so a daily commute never hears a rerun.
    var priorFactsProvider: ((CLLocationCoordinate2D) -> [String])?
    var unexploredDirProvider: ((CLLocationCoordinate2D) -> String?)?

    private func emitPin(coord: CLLocationCoordinate2D, place: String, fact: String, song: String?) {
        let pin = FactPin(
            lat: coord.latitude, lon: coord.longitude,
            place: place, fact: fact, date: Date(), song: song, mode: travelMode.noun
        )
        onNarrationRecorded?(pin)
    }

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
                currentStory = ActiveStory(place: place, coordinate: Coord(location.coordinate))
                onNarrationChange?(place)
                audioController.onPlaybackFinished = { [weak self] in
                    guard let self else { return }
                    self.currentlyPlayingPOIId = nil
                    self.currentNarrationTitle = nil
                    self.currentStory = nil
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

        let repeatVisit = historyStore.lastPlayed(poiId: poi.id) != nil
        prefetchTasks[poi.id] = Task { [weak self] in
            guard let self else { return }
            let t0 = Date()
            do {
                DebugLog.shared.log("RideEngine: generating script — \(poi.name)\(repeatVisit ? " (repeat visit — new angle)" : "")")
                let script = try await scriptClient.generateScript(for: poi, repeatVisit: repeatVisit)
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

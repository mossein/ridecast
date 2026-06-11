import CoreLocation
import SwiftUI

@main
struct RidecastApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appState)
                .preferredColorScheme(.dark)
        }
    }
}

@Observable
@MainActor
final class AppState {
    var pois: [POI] = []
    var isRiding = false
    var poiDistances: [String: Double] = [:]
    var locationEngine = LocationEngine()
    var rideEngine: RideEngine?
    let spotifyAuth: SpotifyAuthController
    private let liveActivity = LiveActivityController()
    private let tts: HumeClient
    private let previewAudio = AudioSessionController()
    private let health = HealthStore()

    /// Mirror walks/rides into Apple Health as workouts (route attached).
    var healthSync: Bool = UserDefaults.standard.bool(forKey: "ridecast.healthSync") {
        didSet {
            UserDefaults.standard.set(healthSync, forKey: "ridecast.healthSync")
            if healthSync { Task { await health.requestAuthorization() } }
        }
    }

    /// Timestamped route points for the current ride (HealthKit needs real CLLocations;
    /// the persisted trail stores bare coordinates). Throttled like the trail.
    private var rideLocations: [CLLocation] = []
    var previewingVoiceID: String?

    // Forwarded to rideEngine for Picker binding
    var chattiness: Chattiness {
        get { rideEngine?.chattiness ?? .normal }
        set { rideEngine?.chattiness = newValue }
    }

    // MARK: - Voice selection

    struct VoiceOption: Identifiable, Sendable {
        let id: String
        let name: String
        let blurb: String
    }

    // Hume Octave Voice Library presets (id = the name passed to the API).
    let voiceOptions: [VoiceOption] = [
        .init(id: "Campfire Narrator", name: "Campfire", blurb: "Warm, intimate storyteller (default)"),
        .init(id: "Articulate ASMR British Narrator", name: "Hush", blurb: "Soft, soothing British"),
        .init(id: "Nature Documentary Narrator", name: "Wander", blurb: "Calm, observational"),
        .init(id: "Literature Professor", name: "Professor", blurb: "Thoughtful, literary"),
        .init(id: "Booming British Narrator", name: "Cinema", blurb: "Rich, cinematic British"),
        .init(id: "Relaxing ASMR Woman", name: "Lull", blurb: "Gentle, calming")
    ]

    var selectedVoiceID: String {
        UserDefaults.standard.string(forKey: HumeClient.voiceDefaultsKey) ?? Secrets.humeVoice
    }

    func selectVoice(_ id: String) {
        UserDefaults.standard.set(id, forKey: HumeClient.voiceDefaultsKey)
        DebugLog.shared.log("Voice → \(voiceOptions.first { $0.id == id }?.name ?? id)")
    }

    private static let voiceSample =
        "Eastbound on Bloor — the streetlights know you're out tonight."

    private var previewTask: Task<Void, Never>?

    /// Tap to preview; tap the playing one to stop; tap another to switch mid-play.
    /// Samples are cached per voice, so replays are instant and cost nothing.
    func previewVoice(_ option: VoiceOption) {
        if previewingVoiceID == option.id {
            previewTask?.cancel()
            previewAudio.stop()
            previewingVoiceID = nil
            return
        }
        previewTask?.cancel()
        if previewAudio.isPlaying { previewAudio.stop() }
        previewingVoiceID = option.id
        DebugLog.shared.log("Voice preview — \(option.name)")
        previewTask = Task {
            do {
                // Bump the version suffix if voiceSample text changes.
                let url = FileManager.default.temporaryDirectory
                    .appending(path: "voice-preview-v2-\(option.id).mp3")
                if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                    let data = try await tts.synthesize(text: Self.voiceSample, voiceID: option.id)
                    try data.write(to: url, options: .atomic)
                }
                guard !Task.isCancelled, previewingVoiceID == option.id else { return }
                previewAudio.onPlaybackFinished = { [weak self] in
                    if self?.previewingVoiceID == option.id { self?.previewingVoiceID = nil }
                }
                previewAudio.play(url: url, label: "preview \(option.name)")
            } catch {
                DebugLog.shared.log("Voice preview failed — \(error.localizedDescription)")
                if previewingVoiceID == option.id { previewingVoiceID = nil }
            }
        }
    }

    init() {
        let anthropic = GrokClient(apiKey: Secrets.xaiKey)
        let hume = HumeClient(apiKey: Secrets.humeKey, voice: Secrets.humeVoice)
        tts = hume
        let spotify = SpotifyClient(clientId: Secrets.spotifyClientId)
        spotifyAuth = SpotifyAuthController(clientId: Secrets.spotifyClientId, client: spotify)
        loadPOIs()
        let engine = RideEngine(
            pois: pois,
            scriptClient: anthropic,
            ttsClient: hume,
            audioController: AudioSessionController(),
            historyStore: PlaybackHistoryStore()
        )
        rideEngine = engine

        locationEngine.onLocationUpdate = { [weak self] location in
            self?.updateDistances(from: location)
            self?.rideEngine?.handleLocation(location)
            self?.updateAreaIfNeeded(location)
            if self?.isRiding == true {
                self?.journeys.addTrailPoint(location.coordinate)
                self?.recordRouteLocation(location)
            }
        }
        locationEngine.onHeadingUpdate = { [weak self] degrees in
            self?.pushHeadingIfNeeded(degrees)
        }
        locationEngine.onAuthorizationChange = { [weak self] status in
            guard let self, self.isRiding else { return }
            if status == .authorizedAlways || status == .authorizedWhenInUse {
                self.locationEngine.start()
            }
        }
        engine.onNeedsLocation = { [weak self] completion in
            self?.locationEngine.requestCurrentLocation { completion($0) }
        }
        engine.nowPlayingProvider = { await spotify.currentTrack() }
        engine.onNarrationChange = { [weak self] title in
            guard let self else { return }
            if let title {
                self.liveActivity.update(statusText: title, detailText: "Tonight's story", isPlaying: true)
            } else {
                // Between stories: show where you actually are, not filler copy.
                let mode = self.rideEngine?.travelMode.noun ?? "ride"
                self.liveActivity.update(
                    statusText: self.currentArea ?? "Listening for places",
                    detailText: self.currentArea != nil ? "On your \(mode)" : "Finding your bearings",
                    isPlaying: false
                )
            }
        }
        engine.onNarrationRecorded = { [weak self] pin in
            self?.journeys.addPin(pin)
        }
        engine.priorStoriesProvider = { [weak self] coord in
            self?.journeys.priorStories(near: coord).map(\.place) ?? []
        }
        engine.priorFactsProvider = { [weak self] coord in
            guard let self else { return [] }
            // Wider net than the warm-callback radius: anything told nearby on past
            // trips becomes a do-not-repeat line for the generator.
            return self.journeys.priorStories(near: coord, within: 300)
                .suffix(6)
                .map { "\($0.place): \(String($0.fact.prefix(110)))" }
        }
        engine.unexploredDirProvider = { [weak self] coord in
            self?.journeys.unexploredDirection(from: coord)
        }

        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        // Headless replay for CLI verification: `simctl launch … -ReplayAutostart YES`.
        if args.contains("-ReplayAutostart") {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.setReplay(true)
            }
        }
        // Auto-present the Spotify auth page: `simctl launch … -SpotifyConnectAutostart YES`.
        if args.contains("-SpotifyConnectAutostart") {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.spotifyAuth.connect()
            }
        }
        // Exercise the code-exchange + Keychain path with a stubbed token response:
        // `simctl launch … -SpotifyStubExchange YES`.
        if args.contains("-SpotifyStubExchange") {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                await self?.spotifyAuth.debugExerciseExchange()
            }
        }
        #endif
    }

    let journeys = JourneyStore()

    func narrateSurroundings() { rideEngine?.narrateSurroundings() }

    func startRide() {
        isRiding = true
        rideLocations = []
        journeys.startJourney(mode: rideEngine?.travelMode.noun ?? "ride")
        liveActivity.start()
        DebugLog.shared.log("AppState: ride started")
        switch locationEngine.authorizationStatus {
        case .notDetermined:
            locationEngine.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            locationEngine.requestAlwaysAuthorization()
            locationEngine.start()
        case .authorizedAlways:
            locationEngine.start()
        default:
            DebugLog.shared.log("AppState: location access denied — cannot track")
        }
        rideEngine?.startDynamicRide()
    }

    func stopRide() {
        // Capture the night's numbers before teardown clears them.
        let summary = currentRideSummary()
        isRiding = false
        locationEngine.stop()
        rideEngine?.stopDynamicRide()
        journeys.endJourney()
        liveActivity.end()
        poiDistances = [:]
        currentArea = nil
        DebugLog.shared.log("AppState: ride stopped")

        if let summary {
            if healthSync {
                let route = rideLocations
                Task { [health] in
                    await health.saveWorkout(
                        modeNoun: summary.mode, start: summary.start, end: summary.end,
                        distanceM: summary.distanceM, locations: route
                    )
                }
            }
            rideEngine?.playSignOff(summary)
        }
        rideLocations = []
    }

    /// The ride's numbers, read off the in-progress journey. Nil if the outing was
    /// too short to be worth a receipt or a workout entry.
    private func currentRideSummary() -> RideEngine.RideSummary? {
        guard let j = journeys.current else { return nil }
        let end = Date()
        let duration = end.timeIntervalSince(j.start)
        guard duration > 120, j.distanceM > 200 || !j.pins.isEmpty else { return nil }
        let kcal = HealthStore.estimatedKcal(modeNoun: j.mode, distanceM: j.distanceM, duration: duration)
        return .init(
            mode: j.mode, start: j.start, end: end, distanceM: j.distanceM,
            places: j.pins.map(\.place), kcal: Int(kcal)
        )
    }

    private func recordRouteLocation(_ location: CLLocation) {
        if let last = rideLocations.last, location.distance(from: last) < 10 { return }
        rideLocations.append(location)
    }

    // MARK: - Live Activity compass

    private var lastHeadingPush = Date.distantPast
    private var lastHeadingValue: Double = -999

    private func pushHeadingIfNeeded(_ degrees: Double) {
        guard isRiding else { return }
        let now = Date()
        let delta = abs(degrees - lastHeadingValue)
        guard now.timeIntervalSince(lastHeadingPush) > 20 || min(delta, 360 - delta) > 15 else { return }
        lastHeadingPush = now
        lastHeadingValue = degrees
        liveActivity.updateHeading(degrees)
    }

    // MARK: - Live Activity area (current street, shown between stories)

    private let areaGeocoder = CLGeocoder()
    private var lastAreaGeocode = Date.distantPast
    private var lastAreaLocation: CLLocation?
    private(set) var currentArea: String?

    /// Reverse-geocode the rider's street, throttled (every ~25s or 150m), so the
    /// Live Activity can show where they are instead of marketing filler.
    private func updateAreaIfNeeded(_ location: CLLocation) {
        guard isRiding, !areaGeocoder.isGeocoding else { return }
        let movedFar = lastAreaLocation.map { location.distance(from: $0) > 150 } ?? true
        guard Date().timeIntervalSince(lastAreaGeocode) > 25 || movedFar else { return }
        lastAreaGeocode = Date()
        lastAreaLocation = location
        areaGeocoder.reverseGeocodeLocation(location) { marks, _ in
            let pm = marks?.first
            let street = pm?.thoroughfare
            let hood = pm?.subLocality ?? pm?.locality
            guard let area = [street, hood].compactMap({ $0 }).first else { return }
            Task { @MainActor [weak self] in
                self?.currentArea = area
                self?.refreshIdleLiveActivity()
            }
        }
    }

    /// Push the current street to the Live Activity, but only while no story is playing.
    private func refreshIdleLiveActivity() {
        guard isRiding, rideEngine?.currentNarrationTitle == nil, let area = currentArea else { return }
        liveActivity.update(
            statusText: area,
            detailText: "On your \(rideEngine?.travelMode.noun ?? "ride")",
            isPlaying: false
        )
    }

    #if DEBUG
    /// Replay Mode toggle (Settings). On: start a ride that takes its locations from
    /// route.gpx instead of GPS, with the script/TTS APIs stubbed. Off: stop and sign off.
    func setReplay(_ on: Bool) {
        if on {
            ReplayController.shared.configure(
                locationEngine: locationEngine,
                onStart: { [weak self] in self?.startReplayRide() },
                onStop: { [weak self] in self?.stopRide() }
            )
            ReplayController.shared.start()
        } else {
            ReplayController.shared.stop()
        }
    }

    /// Like startRide() but without touching real location authorization or the GPS manager —
    /// the replay controller injects fixes directly.
    private func startReplayRide() {
        guard !isRiding else { return }
        isRiding = true
        rideLocations = []
        journeys.startJourney(mode: rideEngine?.travelMode.noun ?? "ride")
        liveActivity.start()
        DebugLog.shared.log("AppState: replay ride started (simulated GPS)")
        rideEngine?.startDynamicRide()
    }
    #endif

    func forcePrefetch(_ poi: POI) { rideEngine?.forcePrefetch(poi) }
    func forcePlay(_ poi: POI)    { rideEngine?.forcePlay(poi) }
    func resetPOI(_ poi: POI)     { rideEngine?.resetPOI(poi) }

    private func updateDistances(from location: CLLocation) {
        for poi in pois {
            let poiLoc = CLLocation(latitude: poi.lat, longitude: poi.lon)
            poiDistances[poi.id] = location.distance(from: poiLoc)
        }
    }

    private func loadPOIs() {
        guard
            let url = Bundle.main.url(forResource: "pois", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let decoded = try? JSONDecoder().decode([POI].self, from: data)
        else { return }
        pois = decoded
    }
}

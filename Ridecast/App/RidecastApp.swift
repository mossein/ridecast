import CoreLocation
import SwiftUI

@main
struct RidecastApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appState)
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
    private let liveActivity = LiveActivityController()
    private let tts: ElevenLabsClient
    private let previewAudio = AudioSessionController()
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

    let voiceOptions: [VoiceOption] = [
        .init(id: "EXAVITQu4vr4xnSDxMaL", name: "Sarah", blurb: "Calm, reassuring (default)"),
        .init(id: "JBFqnCBsd6RMkjVDRZzb", name: "George", blurb: "Warm British storyteller"),
        .init(id: "IKne3meq5aSn9XLyUdCD", name: "Charlie", blurb: "Casual, conversational buddy"),
        .init(id: "XrExE9yKIg1WjnnlVkGX", name: "Matilda", blurb: "Warm, friendly"),
        .init(id: "N2lVS1w4EtoT3dr4eOWO", name: "Callum", blurb: "Gravelly, characterful"),
        .init(id: "pFZP5JQG7iQjIQuC4Bku", name: "Lily", blurb: "Soft British, narration")
    ]

    var selectedVoiceID: String {
        UserDefaults.standard.string(forKey: ElevenLabsClient.voiceDefaultsKey) ?? Secrets.voiceID
    }

    func selectVoice(_ id: String) {
        UserDefaults.standard.set(id, forKey: ElevenLabsClient.voiceDefaultsKey)
        DebugLog.shared.log("Voice → \(voiceOptions.first { $0.id == id }?.name ?? id)")
    }

    private static let voiceSample =
        "Rolling east on Bloor, the old Honest Ed's lot on your right. For sixty years its lights were the loudest thing in the city."

    func previewVoice(_ option: VoiceOption) {
        guard previewingVoiceID == nil else { return }
        previewingVoiceID = option.id
        DebugLog.shared.log("Voice preview — \(option.name)")
        Task {
            do {
                let data = try await tts.synthesize(text: Self.voiceSample, voiceID: option.id)
                let url = FileManager.default.temporaryDirectory
                    .appending(path: "voice-preview-\(option.id).mp3")
                try data.write(to: url, options: .atomic)
                previewAudio.onPlaybackFinished = { [weak self] in
                    self?.previewingVoiceID = nil
                    try? FileManager.default.removeItem(at: url)
                }
                previewAudio.play(url: url, label: "preview \(option.name)")
            } catch {
                DebugLog.shared.log("Voice preview failed — \(error.localizedDescription)")
                previewingVoiceID = nil
            }
        }
    }

    init() {
        let anthropic = GrokClient(apiKey: Secrets.xaiKey)
        let elevenlabs = ElevenLabsClient(apiKey: Secrets.elevenLabsKey, voiceID: Secrets.voiceID)
        tts = elevenlabs
        loadPOIs()
        let engine = RideEngine(
            pois: pois,
            scriptClient: anthropic,
            ttsClient: elevenlabs,
            audioController: AudioSessionController(),
            historyStore: PlaybackHistoryStore()
        )
        rideEngine = engine

        locationEngine.onLocationUpdate = { [weak self] location in
            self?.updateDistances(from: location)
            self?.rideEngine?.handleLocation(location)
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
        let spotify = SpotifyClient(
            clientId: Secrets.spotifyClientId,
            clientSecret: Secrets.spotifyClientSecret,
            refreshToken: Secrets.spotifyRefreshToken
        )
        engine.nowPlayingProvider = { await spotify.currentTrack() }
        engine.onNarrationChange = { [weak self] title in
            guard let self else { return }
            if let title {
                self.liveActivity.update(statusText: title, detailText: "now playing", isPlaying: true)
            } else {
                self.liveActivity.update(statusText: "Listening for places", detailText: "Toronto night ride", isPlaying: false)
            }
        }
    }

    func narrateSurroundings() { rideEngine?.narrateSurroundings() }

    func startRide() {
        isRiding = true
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
        isRiding = false
        locationEngine.stop()
        rideEngine?.stopDynamicRide()
        liveActivity.end()
        poiDistances = [:]
        DebugLog.shared.log("AppState: ride stopped")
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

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

    // Forwarded to rideEngine for Picker binding
    var chattiness: Chattiness {
        get { rideEngine?.chattiness ?? .normal }
        set { rideEngine?.chattiness = newValue }
    }

    init() {
        loadPOIs()
        let anthropic = AnthropicClient(apiKey: Secrets.anthropicKey)
        let elevenlabs = ElevenLabsClient(apiKey: Secrets.elevenLabsKey, voiceID: Secrets.voiceID)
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
        locationEngine.onAuthorizationChange = { [weak self] status in
            guard let self, self.isRiding else { return }
            if status == .authorizedAlways || status == .authorizedWhenInUse {
                self.locationEngine.start()
            }
        }
    }

    func startRide() {
        isRiding = true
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
    }

    func stopRide() {
        isRiding = false
        locationEngine.stop()
        poiDistances = [:]
        DebugLog.shared.log("AppState: ride stopped")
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

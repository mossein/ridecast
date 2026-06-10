import CoreLocation
import Foundation
import Observation

@Observable
@MainActor
final class LocationEngine: NSObject {
    private(set) var location: CLLocation?
    private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    var onLocationUpdate: ((CLLocation) -> Void)?
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
    }

    func requestWhenInUseAuthorization() {
        manager.requestWhenInUseAuthorization()
    }

    func requestAlwaysAuthorization() {
        manager.requestAlwaysAuthorization()
    }

    func start() {
        DebugLog.shared.log("LocationEngine: startUpdatingLocation")
        manager.startUpdatingLocation()
    }

    func stop() {
        DebugLog.shared.log("LocationEngine: stopUpdatingLocation")
        manager.stopUpdatingLocation()
    }
}

extension LocationEngine: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor [weak self] in
            self?.location = loc
            self?.onLocationUpdate?(loc)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let msg = error.localizedDescription
        Task { @MainActor in
            DebugLog.shared.log("LocationEngine: error — \(msg)")
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.authorizationStatus = status
            DebugLog.shared.log("LocationEngine: auth → \(status.shortDescription)")
            self.onAuthorizationChange?(status)
        }
    }
}

private extension CLAuthorizationStatus {
    var shortDescription: String {
        switch self {
        case .notDetermined: "notDetermined"
        case .restricted: "restricted"
        case .denied: "denied"
        case .authorizedAlways: "authorizedAlways"
        case .authorizedWhenInUse: "authorizedWhenInUse"
        @unknown default: "unknown(\(rawValue))"
        }
    }
}

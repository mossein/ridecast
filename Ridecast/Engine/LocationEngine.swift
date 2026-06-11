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
    var onHeadingUpdate: ((Double) -> Void)?

    private let manager = CLLocationManager()
    private var oneShotHandlers: [(CLLocation) -> Void] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.headingFilter = 5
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
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
    }

    func stop() {
        DebugLog.shared.log("LocationEngine: stopUpdatingLocation")
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
    }

    /// One-shot fix for the "narrate here" test. Uses a fresh cached fix if available,
    /// otherwise requests a single location (asking for permission first if needed).
    func requestCurrentLocation(_ handler: @escaping (CLLocation) -> Void) {
        if let loc = location, Date().timeIntervalSince(loc.timestamp) < 15 {
            handler(loc)
            return
        }
        oneShotHandlers.append(handler)
        switch authorizationStatus {
        case .notDetermined:
            requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        default:
            DebugLog.shared.log("LocationEngine: one-shot blocked — no auth")
            oneShotHandlers.removeAll()
        }
    }

#if DEBUG
    /// Replay Mode entry point: inject a simulated fix through the exact same fan-out the
    /// CLLocationManager delegate uses, so the whole pipeline runs with no real GPS.
    func injectSimulatedLocation(_ loc: CLLocation) {
        location = loc
        onLocationUpdate?(loc)
        if loc.course >= 0 { onHeadingUpdate?(loc.course) }
        flushOneShot(loc)
    }
#endif

    private func flushOneShot(_ loc: CLLocation) {
        guard !oneShotHandlers.isEmpty else { return }
        let handlers = oneShotHandlers
        oneShotHandlers.removeAll()
        for h in handlers { h(loc) }
    }
}

extension LocationEngine: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor [weak self] in
            self?.location = loc
            self?.onLocationUpdate?(loc)
            self?.flushOneShot(loc)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let degrees = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        guard degrees >= 0 else { return }
        Task { @MainActor [weak self] in
            self?.onHeadingUpdate?(degrees)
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
            if !self.oneShotHandlers.isEmpty,
               status == .authorizedAlways || status == .authorizedWhenInUse {
                self.manager.requestLocation()
            }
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

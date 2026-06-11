#if DEBUG
import CoreLocation
import Foundation
import Observation
import Synchronization

/// Replay Mode — a DEBUG-only harness that drives the full ride pipeline off a recorded
/// GPX track instead of real GPS, with the network clients stubbed so a simulator replay
/// costs no API credits. The entire file is compiled out of release builds, so none of
/// this can ever ship or run on a device.

/// Cross-actor flags + canned payloads shared with the network clients. The script and TTS
/// clients run off the main actor, so the "are we stubbing?" switch lives in an `Atomic`.
enum ReplayFlags {
    /// Flipped on while a replay is running. Read by GrokClient/HumeClient before each call.
    static let stubNetwork = Atomic<Bool>(false)
    static var isStubbingNetwork: Bool { stubNetwork.load(ordering: .relaxed) }

    /// Returned in place of a generated script. Plainly fake so it's obvious in the console
    /// that no model was called.
    static func cannedScript() -> String {
        "Replay narration — rolling through the simulated Toronto night, streetlights ticking past. This script never touched the network."
    }

    /// ~0.4 s of silence as a valid MP3. The pipeline writes synthesized audio to disk and
    /// plays it through AudioSessionController, which fires the completion that unblocks the
    /// next narration — so the stub must be a real, playable file, not empty Data.
    static let silentMP3 = Data(base64Encoded:
        "SUQzBAAAAAAAIlRTU0UAAAAOAAADTGF2ZjYyLjMuMTAwAAAAAAAAAAAAAAD/+0DAAAAAAAAAAAAAAAAAAAAAAABJbmZvAAAADwAAABEAAAeeACUlJSUlMzMzMzMzQEBAQEBATk5OTk5OXFxcXFxcaWlpaWlpd3d3d3d3hYWFhYWFkpKSkpKgoKCgoKCurq6urq67u7u7u7vJycnJycnX19fX19fk5OTk5OTy8vLy8vL//////wAAAABMYXZjNjIuMTEAAAAAAAAAAAAAAAAkBVgAAAAAAAAHnhDRGgcAAAAAAP/7EMQAA8AAAaQAAAAgAAA0gAAABExBTUUzLjEwMFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVV//sQxCmDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVUxBTUUzLjEwMFVVVVX/+xDEUwPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVTEFNRTMuMTAwVVVVVf/7EMR8g8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVV//sQxKYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVUxBTUUzLjEwMFVVVVX/+xDEz4PAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVTEFNRTMuMTAwVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVV//sQxNYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVUxBTUUzLjEwMFVVVVX/+xDE1gPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVTEFNRTMuMTAwVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVV//sQxNYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVUxBTUUzLjEwMFVVVVX/+xDE1gPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//sQxNYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVX/+xDE1gPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//sQxNYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVU="
    )!
}

/// Parses `Testing/route.gpx` (bundled as a resource) into densely-interpolated CLLocations
/// and feeds them into LocationEngine in real time (or 10× faster), exactly as if they had
/// arrived from CLLocationManager. The same `onLocationUpdate` fan-out runs, so RideEngine,
/// POI detection, narration, the trail, and the Live Activity all behave normally.
@MainActor
@Observable
final class ReplayController {
    static let shared = ReplayController()

    enum Speed: Double, CaseIterable, Identifiable, Hashable {
        case realtime = 1
        case fast = 10
        var id: Double { rawValue }
        var label: String { self == .realtime ? "1×" : "10×" }
    }

    private(set) var isActive = false
    var speed: Speed = .realtime

    private weak var locationEngine: LocationEngine?
    private var onStart: (() -> Void)?
    private var onStop: (() -> Void)?
    private var driveTask: Task<Void, Never>?

    private init() {}

    func configure(locationEngine: LocationEngine, onStart: @escaping () -> Void, onStop: @escaping () -> Void) {
        self.locationEngine = locationEngine
        self.onStart = onStart
        self.onStop = onStop
    }

    func start() {
        guard !isActive, let locationEngine else { return }
        guard let fixes = Self.loadRoute(), fixes.count >= 2 else {
            DebugLog.shared.log("⟦replay⟧ route.gpx missing or unparseable — cannot start")
            return
        }
        isActive = true
        ReplayFlags.stubNetwork.store(true, ordering: .relaxed)
        DebugLog.shared.log("⟦replay⟧ START — \(fixes.count) simulated fixes at \(speed.label), network stubbed")

        // Deliver the first fix synchronously so the welcome's one-shot location request
        // resolves from a fresh cached fix — no real GPS, no permission dialog, no race.
        locationEngine.injectSimulatedLocation(fixes[0].location(at: Date()))
        onStart?()

        let multiplier = speed.rawValue
        driveTask = Task { [weak self] in
            for i in 1..<fixes.count {
                let dt = fixes[i].simTime - fixes[i - 1].simTime
                try? await Task.sleep(for: .seconds(max(0, dt / multiplier)))
                if Task.isCancelled { return }
                guard let self, self.isActive, let le = self.locationEngine else { return }
                le.injectSimulatedLocation(fixes[i].location(at: Date()))
            }
            guard let self, self.isActive else { return }
            DebugLog.shared.log("⟦replay⟧ route complete — \(fixes.count) fixes delivered")
            self.finish()
        }
    }

    func stop() {
        guard isActive else { return }
        driveTask?.cancel()
        driveTask = nil
        finish()
        DebugLog.shared.log("⟦replay⟧ STOP")
    }

    /// Tear down the replay state and hand the ride back to AppState to close out (sign-off etc.).
    private func finish() {
        guard isActive else { return }
        isActive = false
        driveTask = nil
        ReplayFlags.stubNetwork.store(false, ordering: .relaxed)
        onStop?()
    }

    // MARK: - GPX → interpolated fixes

    /// A single simulated location sample. The CLLocation is built at emit time so its
    /// timestamp is "now" — freshness checks and cooldowns key off the wall clock.
    private struct Fix {
        let coordinate: CLLocationCoordinate2D
        let course: CLLocationDirection
        let speed: CLLocationSpeed
        let simTime: TimeInterval

        func location(at timestamp: Date) -> CLLocation {
            CLLocation(
                coordinate: coordinate, altitude: 0,
                horizontalAccuracy: 5, verticalAccuracy: 5,
                course: course, speed: speed, timestamp: timestamp
            )
        }
    }

    private struct Waypoint {
        let lat: Double
        let lon: Double
        let simTime: TimeInterval
    }

    private static func loadRoute() -> [Fix]? {
        guard let url = Bundle.main.url(forResource: "route", withExtension: "gpx"),
              let data = try? Data(contentsOf: url),
              let xml = String(data: data, encoding: .utf8) else { return nil }
        let waypoints = parseWaypoints(xml)
        guard waypoints.count >= 2 else { return nil }
        return interpolate(waypoints)
    }

    private static func parseWaypoints(_ xml: String) -> [Waypoint] {
        let pattern = #"<trkpt\s+lat="([-0-9.]+)"\s+lon="([-0-9.]+)">.*?<time>([^<]+)</time>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let iso = ISO8601DateFormatter()
        let range = NSRange(xml.startIndex..., in: xml)

        var dated: [(lat: Double, lon: Double, date: Date)] = []
        for m in regex.matches(in: xml, range: range) {
            guard let latR = Range(m.range(at: 1), in: xml),
                  let lonR = Range(m.range(at: 2), in: xml),
                  let timeR = Range(m.range(at: 3), in: xml),
                  let lat = Double(xml[latR]),
                  let lon = Double(xml[lonR]),
                  let date = iso.date(from: String(xml[timeR])) else { continue }
            dated.append((lat, lon, date))
        }
        guard let t0 = dated.first?.date else { return [] }
        return dated.map { Waypoint(lat: $0.lat, lon: $0.lon, simTime: $0.date.timeIntervalSince(t0)) }
    }

    /// Sparse 2-minute waypoints become ~5-second samples with realistic per-segment speed
    /// and course, so motion classification and approach detection see a believable ride.
    private static func interpolate(_ wps: [Waypoint]) -> [Fix] {
        let stepSec: TimeInterval = 5
        var fixes: [Fix] = []

        for i in 0..<(wps.count - 1) {
            let a = wps[i], b = wps[i + 1]
            let segDuration = b.simTime - a.simTime
            let segDist = CLLocation(latitude: a.lat, longitude: a.lon)
                .distance(from: CLLocation(latitude: b.lat, longitude: b.lon))
            let speed = segDuration > 0 ? segDist / segDuration : 0
            let course = bearing(fromLat: a.lat, fromLon: a.lon, toLat: b.lat, toLon: b.lon)
            let steps = max(1, Int(segDuration / stepSec))
            for s in 0..<steps {
                let f = Double(s) / Double(steps)
                fixes.append(Fix(
                    coordinate: .init(latitude: a.lat + (b.lat - a.lat) * f,
                                      longitude: a.lon + (b.lon - a.lon) * f),
                    course: course, speed: speed,
                    simTime: a.simTime + segDuration * f
                ))
            }
        }
        if let last = wps.last {
            fixes.append(Fix(
                coordinate: .init(latitude: last.lat, longitude: last.lon),
                course: fixes.last?.course ?? 0, speed: 0, simTime: last.simTime
            ))
        }
        return fixes
    }

    private static func bearing(fromLat: Double, fromLon: Double, toLat: Double, toLon: Double) -> Double {
        let φ1 = fromLat * .pi / 180, φ2 = toLat * .pi / 180
        let Δλ = (toLon - fromLon) * .pi / 180
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
}
#endif

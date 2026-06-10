import CoreLocation
import Foundation
import Observation
import WidgetKit

@MainActor
@Observable
final class JourneyStore {
    private(set) var journeys: [Journey] = []
    private(set) var current: Journey?
    /// ~110 m grid cells the rider has ever touched — drives "fog of war" / exploration.
    private(set) var litCells: Set<String> = []

    private let fileURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appending(path: "journeys.json")
        load()
    }

    var litCount: Int { litCells.count }

    /// All completed trails plus the in-progress one (for drawing on the map).
    var allTrails: [[Coord]] {
        var t = journeys.map(\.trail).filter { $0.count > 1 }
        if let cur = current, cur.trail.count > 1 { t.append(cur.trail) }
        return t
    }

    var allPins: [FactPin] {
        journeys.flatMap(\.pins) + (current?.pins ?? [])
    }

    // MARK: - Recording

    func startJourney(mode: String) {
        current = Journey(start: Date(), mode: mode, trail: [], pins: [], distanceM: 0)
    }

    func addTrailPoint(_ c: CLLocationCoordinate2D) {
        guard var j = current else { return }
        if let last = j.trail.last {
            let d = last.location.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
            guard d >= 12 else { return }  // throttle so trails stay light
            j.distanceM += d
        }
        j.trail.append(Coord(c))
        current = j
        litCells.insert(Self.cellKey(c))
    }

    func addPin(_ pin: FactPin) {
        current?.pins.append(pin)
        litCells.insert(Self.cellKey(pin.coordinate))
        save()  // checkpoint so a crash mid-ride doesn't lose collected stories
    }

    func endJourney() {
        guard var j = current else { return }
        j.end = Date()
        current = nil
        // Keep only journeys that actually went somewhere or learned something.
        if j.trail.count > 1 || !j.pins.isEmpty {
            journeys.insert(j, at: 0)
        }
        save()
    }

    func deleteJourney(_ id: UUID) {
        journeys.removeAll { $0.id == id }
        rebuildLitCells()
        save()
    }

    // MARK: - Rediscovery + nudge (feed the narrator)

    /// Past stories near a spot (excludes the current journey) — for "last time here…".
    func priorStories(near c: CLLocationCoordinate2D, within meters: Double = 90) -> [FactPin] {
        let here = CLLocation(latitude: c.latitude, longitude: c.longitude)
        return journeys.flatMap(\.pins).filter {
            CLLocation(latitude: $0.lat, longitude: $0.lon).distance(from: here) <= meters
        }
    }

    /// A cardinal direction with unexplored ground ~300 m away, if one stands out.
    func unexploredDirection(from c: CLLocationCoordinate2D) -> String? {
        let step = 0.0027  // ~300 m
        let dirs: [(String, Double, Double)] = [
            ("north", step, 0), ("east", 0, step),
            ("south", -step, 0), ("west", 0, -step)
        ]
        let unseen = dirs.filter { _, dLat, dLon in
            !litCells.contains(Self.cellKey(.init(latitude: c.latitude + dLat, longitude: c.longitude + dLon)))
        }
        // Only nudge if some directions are explored and some aren't (i.e. there's a real edge).
        guard unseen.count >= 1, unseen.count < 4 else { return nil }
        return unseen.first?.0
    }

    // MARK: - Persistence

    private static func cellKey(_ c: CLLocationCoordinate2D) -> String {
        let la = (c.latitude * 1000).rounded() / 1000
        let lo = (c.longitude * 1000).rounded() / 1000
        return "\(la),\(lo)"
    }

    private func rebuildLitCells() {
        litCells = Set(journeys.flatMap(\.trail).map { Self.cellKey($0.coordinate) })
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Journey].self, from: data) else { return }
        journeys = decoded
        rebuildLitCells()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(journeys) else { return }
        try? data.write(to: fileURL, options: .atomic)
        writeWidgetSnapshot()
    }

    /// Mirror a tiny summary into the App Group so the home-screen widget can read it
    /// without decoding the heavy trail data, then nudge WidgetKit to refresh.
    private func writeWidgetSnapshot() {
        guard let url = WidgetSnapshot.fileURL else { return }
        let last = journeys.first
        let snapshot = WidgetSnapshot(
            lastJourneyTitle: last?.title,
            lastJourneyDate: last?.start,
            lastDistanceM: last?.distanceM ?? 0,
            lastStoryCount: last?.pins.count ?? 0,
            litBlocks: litCells.count,
            journeyCount: journeys.count
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

import CoreLocation
import Foundation

struct Coord: Codable, Hashable, Sendable {
    var lat: Double
    var lon: Double

    init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
    init(_ c: CLLocationCoordinate2D) { lat = c.latitude; lon = c.longitude }

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var location: CLLocation { .init(latitude: lat, longitude: lon) }
}

/// A story the city told you, pinned where it happened.
struct FactPin: Codable, Identifiable, Hashable, Sendable {
    var id: UUID = UUID()
    var lat: Double
    var lon: Double
    var place: String
    var fact: String
    var date: Date
    var song: String?
    var mode: String   // "walk" / "ride" / "drive"

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

/// One trip: its path and the stories collected along it.
struct Journey: Codable, Identifiable, Sendable {
    var id: UUID = UUID()
    var start: Date
    var end: Date?
    var mode: String
    var trail: [Coord]
    var pins: [FactPin]
    var distanceM: Double

    var title: String {
        pins.first?.place ?? "A \(mode)"
    }
}

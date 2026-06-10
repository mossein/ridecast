import ActivityKit
import Foundation

struct RideActivityAttributes: ActivityAttributes {
    // No static data needed — the ride is the context.
    struct ContentState: Codable, Hashable {
        var statusText: String   // "Listening for places" / a POI name
        var detailText: String   // "Toronto night ride" / "now playing"
        var isPlaying: Bool
        var headingDegrees: Double?  // course over ground; drives the island compass
    }
}

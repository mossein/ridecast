import Foundation

/// Compact ride summary shared with the home-screen widget via the App Group.
/// Deliberately small — the widget never decodes full journey trails.
struct WidgetSnapshot: Codable, Sendable {
    var lastJourneyTitle: String?
    var lastJourneyDate: Date?
    var lastDistanceM: Double
    var lastStoryCount: Int
    var litBlocks: Int
    var journeyCount: Int

    static let appGroupID = "group.com.mossein.ridecast"
    static let fileName = "widget-snapshot.json"

    static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appending(path: fileName)
    }

    static let empty = WidgetSnapshot(
        lastJourneyTitle: nil, lastJourneyDate: nil,
        lastDistanceM: 0, lastStoryCount: 0, litBlocks: 0, journeyCount: 0
    )
}

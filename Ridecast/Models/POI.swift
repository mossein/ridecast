import Foundation

struct POI: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let lat: Double
    let lon: Double
    let triggerRadiusM: Double
    let facts: [String]
    let vibeNote: String?
    let priority: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, lat, lon
        case triggerRadiusM = "trigger_radius_m"
        case facts
        case vibeNote = "vibe_note"
        case priority
    }

    var effectivePriority: Int { priority ?? 2 }
}

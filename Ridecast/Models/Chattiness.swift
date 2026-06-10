import Foundation

enum Chattiness: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case rare = 1
    case normal = 2
    case chatty = 3

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .rare: "Rare"
        case .normal: "Normal"
        case .chatty: "Chatty"
        }
    }

    func allows(priority: Int) -> Bool {
        priority <= rawValue
    }
}

import Foundation
import Observation

@Observable
@MainActor
final class DebugLog {
    static let shared = DebugLog()

    struct Entry: Identifiable, Sendable {
        let id = UUID()
        let timestamp: Date
        let message: String

        private static let timeFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss.SSS"
            return f
        }()

        var formattedLine: String {
            "\(Self.timeFormatter.string(from: timestamp))  \(message)"
        }
    }

    private(set) var entries: [Entry] = []

    private init() {}

    func log(_ message: String) {
        entries.append(Entry(timestamp: Date(), message: message))
        if entries.count > 500 {
            entries.removeFirst(entries.count - 500)
        }
    }
}

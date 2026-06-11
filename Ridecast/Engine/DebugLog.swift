import Foundation
import Observation
import os

@Observable
@MainActor
final class DebugLog {
    static let shared = DebugLog()

    /// Mirror every line to the unified log so it's visible outside the app (Console.app,
    /// `log stream`, simulator CLI verification) — not just in the in-app console.
    private static let logger = Logger(subsystem: "com.mossein.ridecast", category: "ride")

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
        Self.logger.log("\(message, privacy: .public)")
        entries.append(Entry(timestamp: Date(), message: message))
        if entries.count > 500 {
            entries.removeFirst(entries.count - 500)
        }
    }
}

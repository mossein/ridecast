import Foundation

final class PlaybackHistoryStore {
    private let key = "ridecast.playbackHistory"

    func lastPlayed(poiId: String) -> Date? {
        load()[poiId]
    }

    func record(poiId: String) {
        var dict = load()
        dict[poiId] = Date()
        save(dict)
    }

    private func load() -> [String: Date] {
        guard
            let data = UserDefaults.standard.data(forKey: key),
            let dict = try? JSONDecoder().decode([String: Date].self, from: data)
        else { return [:] }
        return dict
    }

    private func save(_ dict: [String: Date]) {
        guard let data = try? JSONEncoder().encode(dict) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

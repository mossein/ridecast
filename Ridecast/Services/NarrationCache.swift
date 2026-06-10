import CryptoKit
import Foundation

final class NarrationCache: @unchecked Sendable {
    static let shared = NarrationCache()

    private let dir: URL

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = caches.appending(path: "Narrations", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func cachedURL(for poi: POI) -> URL? {
        let url = fileURL(for: poi)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    func fileURL(for poi: POI) -> URL {
        dir.appending(path: "\(cacheKey(for: poi)).mp3")
    }

    func save(_ data: Data, for poi: POI) throws {
        try data.write(to: fileURL(for: poi), options: .atomic)
    }

    func cacheKey(for poi: POI) -> String {
        "\(poi.id)-\(factsHash(poi))"
    }

    private func factsHash(_ poi: POI) -> String {
        let input = Data((poi.facts.joined() + (poi.vibeNote ?? "")).utf8)
        let digest = SHA256.hash(data: input)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(12))
    }
}

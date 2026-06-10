import Foundation

/// Reads the user's currently-playing Spotify track via the Web API.
/// Auth is a hardcoded long-lived refresh token (personal app — one-time
/// terminal OAuth, no in-app flow). Every failure path returns nil so a
/// Spotify hiccup can never block a narration.
actor SpotifyClient {
    private let clientId: String
    private let clientSecret: String
    private let refreshToken: String
    private var accessToken: String?
    private var tokenExpiry: Date = .distantPast

    init(clientId: String, clientSecret: String, refreshToken: String) {
        self.clientId = clientId
        self.clientSecret = clientSecret
        self.refreshToken = refreshToken
    }

    var isConfigured: Bool {
        !clientId.isEmpty && !clientSecret.isEmpty && !refreshToken.isEmpty
    }

    /// "Track — Artist" if something is actively playing, else nil.
    func currentTrack() async -> String? {
        guard isConfigured else { return nil }
        do {
            let token = try await validAccessToken()
            var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await URLSession.shared.data(for: request)
            // 204 = nothing playing
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

            let decoded = try JSONDecoder().decode(CurrentlyPlaying.self, from: data)
            guard decoded.isPlaying, let item = decoded.item else { return nil }
            let artists = item.artists.map(\.name).joined(separator: ", ")
            return "\(item.name) — \(artists)"
        } catch {
            return nil
        }
    }

    private func validAccessToken() async throws -> String {
        if let token = accessToken, Date() < tokenExpiry { return token }

        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        let basic = Data("\(clientId):\(clientSecret)".utf8).base64EncodedString()
        request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = "grant_type=refresh_token&refresh_token=\(refreshToken)".data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SpotifyError.tokenRefreshFailed
        }
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        accessToken = token.accessToken
        tokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
        return token.accessToken
    }
}

private struct CurrentlyPlaying: Decodable {
    let isPlaying: Bool
    let item: Item?

    enum CodingKeys: String, CodingKey {
        case isPlaying = "is_playing"
        case item
    }

    struct Item: Decodable {
        let name: String
        let artists: [Artist]
    }
    struct Artist: Decodable {
        let name: String
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let expiresIn: Int

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
    }
}

enum SpotifyError: Error {
    case tokenRefreshFailed
}

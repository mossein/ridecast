import Foundation

/// Reads the user's currently-playing Spotify track via the Web API.
///
/// Auth is per-user: an Authorization-Code-with-PKCE refresh token obtained through
/// `SpotifyAuthController` and stored in the Keychain — no client secret lives in the app.
/// The token is read from the Keychain on demand, so connect/disconnect take effect without
/// rebuilding this client. Every failure path returns nil so a Spotify hiccup can never
/// block a narration.
actor SpotifyClient {
    private let clientId: String
    private var accessToken: String?
    private var tokenExpiry: Date = .distantPast

    private static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!

    init(clientId: String) {
        self.clientId = clientId
    }

    /// True once the user has connected an account (a refresh token is in the Keychain).
    var isConfigured: Bool {
        !clientId.isEmpty && SpotifyTokenStore.hasRefreshToken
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

    // MARK: - Auth code exchange (PKCE)

    /// Exchange an authorization code for tokens (PKCE — no client secret) and persist the
    /// refresh token to the Keychain. Returns true on success. Nil-safe: never throws.
    func exchangeCode(_ code: String, verifier: String, redirectURI: String) async -> Bool {
        do {
            let (data, status): (Data, Int)
            #if DEBUG
            if SpotifyDebug.isStubbingExchange {
                await MainActor.run {
                    DebugLog.shared.log("Spotify: ⟦stub⟧ code-exchange — returning canned token response, no network")
                }
                (data, status) = (SpotifyDebug.cannedTokenJSON, 200)
            } else {
                (data, status) = try await postToken([
                    "grant_type": "authorization_code",
                    "code": code,
                    "redirect_uri": redirectURI,
                    "client_id": clientId,
                    "code_verifier": verifier
                ])
            }
            #else
            (data, status) = try await postToken([
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": redirectURI,
                "client_id": clientId,
                "code_verifier": verifier
            ])
            #endif

            guard status == 200 else {
                await MainActor.run { DebugLog.shared.log("Spotify: code exchange HTTP \(status)") }
                return false
            }
            let token = try JSONDecoder().decode(TokenResponse.self, from: data)
            guard let refresh = token.refreshToken else {
                await MainActor.run { DebugLog.shared.log("Spotify: exchange response had no refresh_token") }
                return false
            }
            SpotifyTokenStore.save(refresh)
            accessToken = token.accessToken
            tokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
            await MainActor.run {
                DebugLog.shared.log("Spotify: code exchanged — refresh token saved to Keychain")
            }
            return true
        } catch {
            await MainActor.run { DebugLog.shared.log("Spotify: code exchange error — \(error.localizedDescription)") }
            return false
        }
    }

    // MARK: - Token refresh (PKCE)

    private func validAccessToken() async throws -> String {
        if let token = accessToken, Date() < tokenExpiry { return token }
        guard let refresh = SpotifyTokenStore.refreshToken else { throw SpotifyError.notConnected }

        let (data, status) = try await postToken([
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": clientId
        ])
        guard status == 200 else { throw SpotifyError.tokenRefreshFailed }

        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        accessToken = token.accessToken
        tokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
        // Spotify may rotate the refresh token on refresh — persist the new one if present.
        if let rotated = token.refreshToken { SpotifyTokenStore.save(rotated) }
        return token.accessToken
    }

    /// POST a form body to the token endpoint. PKCE means no Basic auth header — the client
    /// id rides in the body and there is no secret.
    private func postToken(_ fields: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = fields
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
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
    let refreshToken: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
    }
}

enum SpotifyError: Error {
    case tokenRefreshFailed
    case notConnected
}

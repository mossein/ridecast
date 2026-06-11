import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import UIKit

/// Drives per-user Spotify sign-in: Authorization Code + PKCE through
/// ASWebAuthenticationSession, with the resulting refresh token kept in the Keychain. No
/// client secret is involved. Publishes `isConnected` for the Settings UI.
@MainActor
@Observable
final class SpotifyAuthController: NSObject {
    private let clientId: String
    private let client: SpotifyClient

    private let redirectURI = "ridecast://spotify-callback"
    private let callbackScheme = "ridecast"
    private let scope = "user-read-currently-playing"

    private(set) var isConnected: Bool
    private(set) var isConnecting = false

    private var session: ASWebAuthenticationSession?
    private var pendingVerifier: String?

    init(clientId: String, client: SpotifyClient) {
        self.clientId = clientId
        self.client = client
        self.isConnected = SpotifyTokenStore.hasRefreshToken
        super.init()
    }

    /// Present the Spotify authorization page and, on approval, exchange the code for tokens.
    func connect() {
        guard !isConnecting else { return }
        let verifier = PKCE.makeVerifier()
        pendingVerifier = verifier
        let state = UUID().uuidString

        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            .init(name: "client_id", value: clientId),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "scope", value: scope),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            .init(name: "state", value: state)
        ]
        guard let url = comps.url else {
            DebugLog.shared.log("Spotify: could not build authorize URL")
            return
        }
        DebugLog.shared.log("Spotify: presenting authorization page — \(url.absoluteString)")
        isConnecting = true

        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { [weak self] callbackURL, error in
            Task { @MainActor in self?.handleCallback(callbackURL, error: error, expectedState: state) }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        session.start()
    }

    func disconnect() {
        SpotifyTokenStore.clear()
        isConnected = false
        DebugLog.shared.log("Spotify: disconnected — token cleared from Keychain")
    }

    private func handleCallback(_ url: URL?, error: (any Error)?, expectedState: String) {
        isConnecting = false
        session = nil

        if let error {
            // User cancellation lands here too — that's a normal, quiet outcome.
            DebugLog.shared.log("Spotify: authorization dismissed — \(error.localizedDescription)")
            return
        }
        guard let url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            DebugLog.shared.log("Spotify: callback had no query")
            return
        }
        if let returnedState = items.first(where: { $0.name == "state" })?.value, returnedState != expectedState {
            DebugLog.shared.log("Spotify: state mismatch — ignoring callback")
            return
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            let reason = items.first(where: { $0.name == "error" })?.value ?? "no code"
            DebugLog.shared.log("Spotify: authorization returned \(reason)")
            return
        }
        guard let verifier = pendingVerifier else { return }
        pendingVerifier = nil
        Task { await exchange(code: code, verifier: verifier) }
    }

    private func exchange(code: String, verifier: String) async {
        let ok = await client.exchangeCode(code, verifier: verifier, redirectURI: redirectURI)
        isConnected = ok
        DebugLog.shared.log("Spotify: \(ok ? "connected ✓" : "connection failed")")
    }

    #if DEBUG
    /// Exercise the real code-exchange + Keychain path against a stubbed token response,
    /// no network. Used by the `-SpotifyStubExchange` launch arg for CLI verification.
    func debugExerciseExchange() async {
        DebugLog.shared.log("Spotify: ⟦stub⟧ exercising code-exchange path")
        SpotifyDebug.stubExchange.store(true, ordering: .relaxed)
        await exchange(code: "DEBUG_AUTH_CODE", verifier: "DEBUG_VERIFIER")
        SpotifyDebug.stubExchange.store(false, ordering: .relaxed)
    }
    #endif
}

extension SpotifyAuthController: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        return window ?? ASPresentationAnchor()
    }
}

// MARK: - PKCE

enum PKCE {
    /// A high-entropy code verifier (RFC 7636), base64url with no padding.
    static func makeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    /// S256 challenge = base64url(SHA256(verifier)).
    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Keychain

/// The Spotify refresh token, scoped to its own Keychain account.
enum SpotifyTokenStore {
    private static let account = "spotify.refreshToken"

    static var refreshToken: String? { KeychainStore.get(account) }
    static var hasRefreshToken: Bool { refreshToken != nil }
    static func save(_ token: String) { KeychainStore.set(token, for: account) }
    static func clear() { KeychainStore.delete(account) }
}

/// Minimal generic-password Keychain wrapper.
enum KeychainStore {
    private static let service = "com.mossein.ridecast"

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else { return nil }
        return value
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

#if DEBUG
import Synchronization

/// DEBUG-only hooks for exercising the code-exchange path without hitting Spotify.
enum SpotifyDebug {
    static let stubExchange = Atomic<Bool>(false)
    static var isStubbingExchange: Bool { stubExchange.load(ordering: .relaxed) }

    static let cannedTokenJSON = Data(
        #"{"access_token":"stub-access-token","token_type":"Bearer","expires_in":3600,"scope":"user-read-currently-playing","refresh_token":"stub-refresh-token-DEBUG"}"#.utf8
    )
}
#endif

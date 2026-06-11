import Foundation

protocol SpeechSynthesizing: Sendable {
    func synthesize(text: String) async throws -> Data
}

/// Hume Octave 2 text-to-speech. Far cheaper than ElevenLabs (~$7.60/1M chars) and
/// emotion-native — built for expressive storytelling, which is exactly this app.
///
/// Voice character comes from a Voice Library preset (by name); the emotion rides in
/// the prose itself (the script prompt is tuned for an expressive read). Octave 2 does
/// NOT accept a per-request acting `description` — that's Octave 1 only. Octave also
/// doesn't use ElevenLabs [bracket] tags, so we strip any the generator emitted.
final class HumeClient: SpeechSynthesizing {
    static let voiceDefaultsKey = "ridecast.humeVoice"

    private let apiKey: String
    private let defaultVoice: String

    init(apiKey: String, voice: String) {
        self.apiKey = apiKey
        self.defaultVoice = voice
    }

    /// Uses the user-selected voice (persisted) or the default.
    func synthesize(text: String) async throws -> Data {
        let voice = UserDefaults.standard.string(forKey: Self.voiceDefaultsKey) ?? defaultVoice
        return try await synth(text: text, voice: voice)
    }

    /// Explicit voice — used by the in-app voice preview.
    func synthesize(text: String, voiceID: String) async throws -> Data {
        try await synth(text: text, voice: voiceID)
    }

    private func synth(text: String, voice: String) async throws -> Data {
        #if DEBUG
        if ReplayFlags.isStubbingNetwork {
            let preview = String(Self.stripTags(text).prefix(100))
            await MainActor.run {
                DebugLog.shared.log("⟦replay⟧ TTS API stubbed — would synthesize \(text.count) chars (voice \(voice)): \"\(preview)…\"")
            }
            return ReplayFlags.silentMP3
        }
        #endif

        var request = URLRequest(url: URL(string: "https://api.hume.ai/v0/tts/file")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "X-Hume-Api-Key")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        let body: [String: Any] = [
            "utterances": [
                [
                    "text": Self.stripTags(text),
                    "voice": ["name": voice, "provider": "HUME_AI"]
                ]
            ],
            "format": ["type": "mp3"],
            "version": "2",
            "num_generations": 1
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw HumeError.http(status, String(msg.prefix(300)))
        }
        return data
    }

    /// Drop ElevenLabs performance cues like [warmly] — Octave would read them aloud.
    private static func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: "\\[[^\\]]+\\]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum HumeError: LocalizedError {
    case http(Int, String)

    var errorDescription: String? {
        if case .http(let code, let body) = self { return "Hume HTTP \(code): \(body)" }
        return nil
    }
}

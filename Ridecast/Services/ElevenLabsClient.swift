import Foundation

protocol SpeechSynthesizing: Sendable {
    func synthesize(text: String) async throws -> Data
}

final class ElevenLabsClient: SpeechSynthesizing {
    static let voiceDefaultsKey = "ridecast.voiceID"

    private let apiKey: String
    private let defaultVoiceID: String

    init(apiKey: String, voiceID: String) {
        self.apiKey = apiKey
        self.defaultVoiceID = voiceID
    }

    /// Uses the user-selected voice (persisted) or the default.
    func synthesize(text: String) async throws -> Data {
        let vid = UserDefaults.standard.string(forKey: Self.voiceDefaultsKey) ?? defaultVoiceID
        return try await synth(text: text, voiceID: vid)
    }

    /// Explicit voice — used by the in-app voice preview.
    func synthesize(text: String, voiceID: String) async throws -> Data {
        try await synth(text: text, voiceID: voiceID)
    }

    private func synth(text: String, voiceID: String) async throws -> Data {
        let urlString = "https://api.elevenlabs.io/v1/text-to-speech/\(voiceID)?output_format=mp3_44100_128"
        var request = URLRequest(url: URL(string: urlString)!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        let body: [String: Any] = [
            "text": text,
            "model_id": "eleven_v3",
            // stability 0.0 = v3 "Creative" → widest emotional range; tags perform hardest.
            "voice_settings": [
                "stability": 0.0,
                "similarity_boost": 0.75,
                "use_speaker_boost": true
            ] as [String: Any]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw ElevenLabsError.http(status, String(body.prefix(300)))
        }
        return data
    }
}

enum ElevenLabsError: LocalizedError {
    case http(Int, String)

    var errorDescription: String? {
        if case .http(let code, let body) = self { return "ElevenLabs HTTP \(code): \(body)" }
        return nil
    }
}

import Foundation

protocol SpeechSynthesizing: Sendable {
    func synthesize(text: String) async throws -> Data
}

final class ElevenLabsClient: SpeechSynthesizing {
    private let apiKey: String
    private let voiceID: String

    init(apiKey: String, voiceID: String) {
        self.apiKey = apiKey
        self.voiceID = voiceID
    }

    func synthesize(text: String) async throws -> Data {
        let urlString = "https://api.elevenlabs.io/v1/text-to-speech/\(voiceID)?output_format=mp3_44100_128"
        var request = URLRequest(url: URL(string: urlString)!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        let body: [String: Any] = [
            "text": text,
            "model_id": "eleven_v3",
            "voice_settings": ["stability": 0.5, "similarity_boost": 0.75] as [String: Any]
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

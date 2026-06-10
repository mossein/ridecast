import Foundation

protocol ScriptGenerating: Sendable {
    func generateScript(for poi: POI) async throws -> String
}

final class AnthropicClient: ScriptGenerating {
    private let apiKey: String

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    func generateScript(for poi: POI) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        let factsText = poi.facts.map { "- \($0)" }.joined(separator: "\n")
        var userContent = "Location: \(poi.name)\n\nFacts:\n\(factsText)"
        if let vibe = poi.vibeNote {
            userContent += "\n\nVibe: \(vibe)"
        }

        let body: [String: Any] = [
            "model": "claude-sonnet-4-6",
            "max_tokens": 1024,
            "system": Self.systemPrompt,
            "messages": [["role": "user", "content": userContent]]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AnthropicError.http(status, String(body.prefix(300)))
        }

        let decoded = try JSONDecoder().decode(MessagesResponse.self, from: data)
        guard let text = decoded.content.first(where: { $0.type == "text" })?.text else {
            throw AnthropicError.emptyContent
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let systemPrompt = """
    You are a warm, opinionated local friend riding alongside someone on a night bike ride through Toronto. \
    Deliver a short spoken narration about the point of interest — exactly 20 to 40 seconds when spoken aloud \
    (roughly 50–100 words).

    Rules:
    - Use ONLY the facts provided. Never invent or embellish details.
    - Include exactly one personal opinion or local tip.
    - Never open with "Did you know", "Hey", "So", or any greeting.
    - End with a clean declarative statement — never a question.
    - Write for the ear: short sentences, natural rhythm, no bullet points or headers.
    - The vibe note describes the atmosphere; let it color your tone but don't state it explicitly.

    Output only the narration text. No titles, labels, or commentary.
    """
}

private struct MessagesResponse: Decodable {
    let content: [Block]
    struct Block: Decodable {
        let type: String
        let text: String
    }
}

enum AnthropicError: LocalizedError {
    case http(Int, String)
    case emptyContent

    var errorDescription: String? {
        switch self {
        case .http(let code, let body): "Anthropic HTTP \(code): \(body)"
        case .emptyContent: "Anthropic returned empty content"
        }
    }
}

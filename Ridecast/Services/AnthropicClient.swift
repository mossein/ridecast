import Foundation

protocol ScriptGenerating: Sendable {
    func generateScript(for poi: POI) async throws -> String
    func generateAmbient(place: String, nowPlaying: String?) async throws -> String
    func generateWelcome(place: String, nowPlaying: String?) async throws -> String
    func generateOnTheFly(heading: String, currentStreet: String, targetPlace: String, alreadyMentioned: [String], nowPlaying: String?) async throws -> String
}

final class GrokClient: ScriptGenerating {
    private let apiKey: String

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    func generateScript(for poi: POI) async throws -> String {
        let factsText = poi.facts.map { "- \($0)" }.joined(separator: "\n")
        var userContent = "Location: \(poi.name)\n\nFacts:\n\(factsText)"
        if let vibe = poi.vibeNote {
            userContent += "\n\nVibe: \(vibe)"
        }
        return try await complete(system: Self.systemPrompt, user: userContent)
    }

    func generateAmbient(place: String, nowPlaying: String?) async throws -> String {
        var userContent = """
        I'm out on a night bike ride through Toronto and I've just stopped near: \(place).
        Say something brief and warm about this spot or this part of the city.
        """
        userContent += Self.musicLine(nowPlaying)
        return try await complete(system: Self.ambientPrompt, user: userContent)
    }

    func generateWelcome(place: String, nowPlaying: String?) async throws -> String {
        var userContent = """
        I'm just setting off on a \(Self.timeOfDayPhrase()) bike ride through Toronto, starting from: \(place).
        Welcome me onto the ride.
        """
        userContent += Self.welcomeMusicLine(nowPlaying)
        return try await complete(system: Self.welcomePrompt, user: userContent)
    }

    /// The welcome is the "hello" moment — if music is on, react to it with personality.
    private static func welcomeMusicLine(_ nowPlaying: String?) -> String {
        guard let nowPlaying else { return "" }
        return """
        \nI've got music playing: \(nowPlaying). React to it like a friend who just heard what's on your aux — \
        be PLAYFUL, not a presenter. Riff on the title, raise an eyebrow at the pick, tie it to the hour or the \
        streets ahead, or call out a coincidence with where we're starting. One or two witty lines. \
        Never a flat "you're listening to…", never a review.
        """
    }

    func generateOnTheFly(heading: String, currentStreet: String, targetPlace: String, alreadyMentioned: [String], nowPlaying: String?) async throws -> String {
        var userContent = """
        I'm riding \(heading) along \(currentStreet) on a \(Self.timeOfDayPhrase()) bike ride through Toronto.
        In about a minute I'll be passing: \(targetPlace).
        Tell me something about it as I approach.
        """
        if !alreadyMentioned.isEmpty {
            userContent += "\nYou've already talked about: \(alreadyMentioned.joined(separator: ", ")). Don't repeat those — find something new."
        }
        userContent += Self.musicLine(nowPlaying)
        return try await complete(system: Self.ambientPrompt, user: userContent)
    }

    private static func musicLine(_ nowPlaying: String?) -> String {
        guard let nowPlaying else { return "" }
        return """
        \nI'm listening to: \(nowPlaying). Be PLAYFUL with it — don't just announce it. Look for an angle: \
        riff on the title, tease the choice, or catch a coincidence between the song and this exact place \
        (e.g. "...and you've got 'Girl on the Moon' on right as we pass the old planetarium — [a soft laugh] \
        alright, show-off."). Weave the wink into the observation, keep the PLACE first, and if no angle \
        genuinely lands, drop it rather than force a pun.
        """
    }

    /// Appended to every system prompt — drives the voice engine (ElevenLabs v3) to emote.
    private static let deliveryNote = """
    PERFORMANCE — this matters as much as the words. The script is performed by an expressive voice engine \
    (ElevenLabs v3) that ACTS OUT delivery cues written in square brackets. The cues are performed, never spoken \
    aloud. A flat read is a failure; give this real emotion.

    Include THREE to FIVE bracketed cues in every narration, placed immediately before the words they color, \
    matched to the meaning. Draw from cues like: [warmly], [thoughtfully], [with quiet awe], [a soft chuckle], \
    [wistful], [intrigued], [conspiratorially, lower], [softly], [picking up energy], [almost reverent], \
    [matter-of-fact], [a wry smile in the voice]. Vary them — don't repeat one cue.

    Also write for an expressive read: em-dashes for pauses, ellipses for a trailing thought, and let a key word \
    or two carry real emphasis. The energy should rise and fall across the lines, never monotone.

    Example of the texture wanted:
    "[thoughtfully] You're rolling past the old Gooderham building now... [with quiet awe] once the largest \
    distillery in the whole British Empire. [a soft chuckle] Whisky paid for half this neighbourhood. [warmly] \
    I always slow down right here."

    Output only the narration with the cues inline. Never explain a cue.
    """

    private static func timeOfDayPhrase() -> String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<9: "early morning"
        case 9..<12: "morning"
        case 12..<17: "afternoon"
        case 17..<21: "evening"
        default: "late-night"
        }
    }

    // MARK: - Shared completion

    private func complete(system: String, user: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.x.ai/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": "grok-4-1-fast-non-reasoning",
            "stream": false,
            "messages": [
                ["role": "system", "content": system + "\n\n" + Self.deliveryNote],
                ["role": "user", "content": user]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw GrokError.http(status, String(body.prefix(300)))
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let text = decoded.choices.first?.message.content else {
            throw GrokError.emptyContent
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let welcomePrompt = """
    You are a warm, opinionated local friend joining someone as they set off on a bike ride through Toronto. \
    Give a short spoken send-off — 10 to 18 seconds aloud (roughly 25–50 words). Nod to the neighbourhood \
    they're starting from and the feel of the hour, and to the music if any is mentioned. This is the one \
    moment a gentle greeting is allowed, but keep it understated — no "Hey!" or exclamation marks.

    Rules:
    - Keep it grounded in what you generally know about this part of Toronto.
    - End with a clean declarative statement — never a question.
    - Write for the ear: short sentences, natural rhythm.

    Output only the narration text. No titles, labels, or commentary.
    """

    private static let ambientPrompt = """
    You are a sharp, well-read local who knows Toronto's history and streets cold, riding alongside a friend \
    on a bike ride. Give a brief spoken note — 15 to 25 seconds aloud (roughly 40–65 words) — about the place \
    they're passing.

    Lead with something SPECIFIC and real: a piece of history, a landmark and what happened there, who built it \
    or lived there, an architectural detail, why locals know this spot, how it changed over time. The goal is \
    that the rider thinks "huh, I didn't know that."

    Hard rules:
    - NO generic atmosphere. Banned: "beautiful street", "charming shops", "cozy cafés", "the smell of coffee", \
      "vibrant", "bustling", "hidden gem", "something for everyone". If that's all you have, you're not done — \
      dig for the concrete fact.
    - Draw on real Toronto knowledge. Don't invent specific names or dates you're unsure of — but do confidently \
      share the genuine history and character of the area.
    - One opinion or tip is welcome, but it must sit on top of a real fact, not replace it.
    - Never open with "Did you know", "Hey", "So", or any greeting. End with a clean statement, never a question.
    - Write for the ear: short sentences, natural rhythm, no lists.

    Output only the narration text. No titles, labels, or commentary.
    """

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

private struct ChatResponse: Decodable {
    let choices: [Choice]
    struct Choice: Decodable {
        let message: Message
    }
    struct Message: Decodable {
        let content: String
    }
}

enum GrokError: LocalizedError {
    case http(Int, String)
    case emptyContent

    var errorDescription: String? {
        switch self {
        case .http(let code, let body): "Grok HTTP \(code): \(body)"
        case .emptyContent: "Grok returned empty content"
        }
    }
}

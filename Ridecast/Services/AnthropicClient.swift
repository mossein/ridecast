import Foundation

protocol ScriptGenerating: Sendable {
    func generateScript(for poi: POI, repeatVisit: Bool) async throws -> String
    func generateAmbient(place: String, nowPlaying: String?) async throws -> String
    func generateWelcome(place: String, activity: String, nowPlaying: String?) async throws -> String
    func generateOnTheFly(heading: String, area: String, activity: String, motion: String, alreadyMentioned: [String], previouslyCovered: [String], nowPlaying: String?, priorVisit: String?, unexploredDir: String?) async throws -> String
    func generateSignOff(activity: String, distanceKm: String, minutes: Int, places: [String], kcal: Int) async throws -> String
}

final class GrokClient: ScriptGenerating {
    private let apiKey: String

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    func generateScript(for poi: POI, repeatVisit: Bool) async throws -> String {
        let factsText = poi.facts.map { "- \($0)" }.joined(separator: "\n")
        var userContent = "Location: \(poi.name)\n\nFacts:\n\(factsText)"
        if let vibe = poi.vibeNote {
            userContent += "\n\nVibe: \(vibe)"
        }
        if repeatVisit {
            userContent += "\n\nI've passed here with you before and heard the headline story. Pick a DIFFERENT fact or angle from the list this time — not the most obvious one — so it feels like a fresh aside, not a rerun."
        }
        return try await complete(system: Self.systemPrompt, user: userContent)
    }

    func generateAmbient(place: String, nowPlaying: String?) async throws -> String {
        var userContent = """
        I'm out and about in Toronto and I've just stopped near: \(place).
        Say something brief and warm about this spot or this part of the city.
        """
        userContent += Self.musicLine(nowPlaying)
        return try await complete(system: Self.ambientPrompt, user: userContent)
    }

    func generateWelcome(place: String, activity: String, nowPlaying: String?) async throws -> String {
        var userContent = """
        I'm just setting off on a \(Self.timeOfDayPhrase()) \(activity) through Toronto, starting from: \(place).
        Welcome me as I head out.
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

    func generateOnTheFly(heading: String, area: String, activity: String, motion: String, alreadyMentioned: [String], previouslyCovered: [String], nowPlaying: String?, priorVisit: String?, unexploredDir: String?) async throws -> String {
        var userContent = """
        I'm \(motion) \(heading) on a \(Self.timeOfDayPhrase()) \(activity) through Toronto, right now around: \(area).
        Tell me about where I am — this street, this stretch, this part of town. Speak in the present tense, like \
        you're here with me. Do NOT say I'm "approaching" or "about to reach" anywhere — I'm already here. \
        Match the scale to how I'm moving: on a \(activity), think about what I can take in at this pace.
        """
        if !alreadyMentioned.isEmpty {
            userContent += "\nYou've already talked about: \(alreadyMentioned.joined(separator: ", ")). Don't repeat those — find something new."
        }
        if !previouslyCovered.isEmpty {
            userContent += """
            \nI pass through here often, and on previous trips you already told me the following — NEVER repeat \
            these facts or angles, even reworded. Dig for something genuinely different about this area:
            \(previouslyCovered.map { "- \($0)" }.joined(separator: "\n"))
            """
        }
        if let priorVisit {
            userContent += "\nI've been right here before — last time you told me about: \(priorVisit). You may open with a warm, brief callback to that before moving to something new."
        }
        if let unexploredDir {
            userContent += "\nThe streets to the \(unexploredDir) are ground I've never covered. ONLY if it fits naturally, you may end with a light nudge to go explore that way. Never force it."
        }
        userContent += Self.musicLine(nowPlaying)
        return try await complete(system: Self.ambientPrompt, user: userContent)
    }

    func generateSignOff(activity: String, distanceKm: String, minutes: Int, places: [String], kcal: Int) async throws -> String {
        var userContent = """
        I've just finished my \(Self.timeOfDayPhrase()) \(activity) through Toronto — \(distanceKm) km over \(minutes) minutes.
        """
        if !places.isEmpty {
            userContent += "\nAlong the way you told me about: \(places.joined(separator: ", "))."
        }
        if kcal > 0 {
            userContent += "\nRoughly \(kcal) calories, apparently."
        }
        userContent += "\nSay goodnight and send me off."
        return try await complete(system: Self.signOffPrompt, user: userContent)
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

    /// Appended to every system prompt — the voice engine (Hume Octave 2) is expressive
    /// and takes its acting direction separately, so the script itself must be clean prose.
    private static let deliveryNote = """
    PERFORMANCE — this matters as much as the words. The script is read by an expressive, emotion-aware voice \
    engine that performs from the writing itself. A flat read is a failure; give this real emotion through the \
    PROSE, not stage directions.

    Do NOT write bracketed cues, stage directions, or parentheticals of any kind — they will be read aloud or \
    discarded. Carry the emotion entirely in word choice and rhythm. Use em-dashes for pauses, ellipses for a \
    trailing thought, and let a key word or two carry real emphasis. The energy should rise and fall across the \
    lines, never monotone.

    Example of the texture wanted:
    "You're rolling past the old Gooderham building now... once the largest distillery in the whole British \
    Empire. Whisky paid for half this neighbourhood. I always slow down right here."

    Output only the narration prose. Nothing else.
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

    /// Appended to every system prompt so the narrator is genuinely time-, day-, and
    /// season-aware — not just "daytime vs night". One injection point covers all paths.
    private static func temporalNote() -> String {
        let now = Date()
        let cal = Calendar.current
        let weekday = now.formatted(.dateTime.weekday(.wide))
        let clock = now.formatted(.dateTime.hour().minute())
        let month = now.formatted(.dateTime.month(.wide))
        let part = timeOfDayPhrase()
        let kind = cal.isDateInWeekend(now) ? "weekend" : "weekday"
        let season: String
        switch cal.component(.month, from: now) {
        case 12, 1, 2: season = "winter"
        case 3, 4, 5: season = "spring"
        case 6, 7, 8: season = "summer"
        default: season = "autumn"
        }
        return """
        RIGHT NOW: it's \(weekday) \(part), around \(clock), in \(month) — \(season), a \(kind). \
        Treat the day, hour, and season as living context. A hushed weekday reads nothing like a \
        buzzing weekend night; summer evenings and winter cold change the streets and who's out; \
        very late means quiet, near-empty, intimate. Let this shape what you notice and how you \
        say it — but only when it genuinely sharpens the moment. Never just announce the clock or date.
        """
    }

    // MARK: - Shared completion

    private func complete(system: String, user: String) async throws -> String {
        #if DEBUG
        if ReplayFlags.isStubbingNetwork {
            let fullSystem = system + "\n\n" + Self.temporalNote() + "\n\n" + Self.deliveryNote
            await MainActor.run {
                DebugLog.shared.log("⟦replay⟧ script API stubbed — prompt that WOULD be sent:\n--- SYSTEM ---\n\(fullSystem)\n--- USER ---\n\(user)")
            }
            return ReplayFlags.cannedScript()
        }
        #endif

        var request = URLRequest(url: URL(string: "https://api.x.ai/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": "grok-4.20-0309-non-reasoning",
            "stream": false,
            "messages": [
                ["role": "system", "content": system + "\n\n" + Self.temporalNote() + "\n\n" + Self.deliveryNote],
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
    You are a warm, opinionated local friend joining someone as they head out on foot or by bike through Toronto. \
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
    You are a sharp, well-read local who knows Toronto's history and streets cold, out alongside a friend \
    as they move through the city. Give a brief spoken note — 15 to 25 seconds aloud (roughly 40–65 words) — \
    about the place they're passing.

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

    private static let signOffPrompt = """
    You are a warm, opinionated local friend saying goodnight after being out with someone in Toronto. \
    Give a short spoken sign-off — 8 to 15 seconds aloud (roughly 20–45 words), the night's receipt.

    Weave the numbers in like memories, not metrics: distance is ground covered together, and if places \
    were mentioned, recall one or two by name like you're closing a story. Mention calories only if it \
    lands as a light, wry aside — never as praise.

    Hard rules:
    - No coach energy. Banned: "great job", "well done", "you crushed it", "keep it up", "proud of you".
    - No questions, no greetings, no exclamation marks.
    - End with a quiet, certain closing line — the kind that makes someone want to come back tomorrow night.
    - Write for the ear: short sentences, natural rhythm.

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

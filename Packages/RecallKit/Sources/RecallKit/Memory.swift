import Foundation

/// Matching that forgives missing diacritics and Latvian case endings (Jānis / Jāņa / Jānim).
public enum TextMatch {
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func words(_ text: String) -> [String] {
        fold(text).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 }
    }

    static func stem(_ word: String) -> String {
        word.count <= 4 ? word : String(word.prefix(max(4, word.count - 2)))
    }

    static let stopWords: Set<String> = [
        "the", "and", "what", "who", "when", "where", "did", "was", "were", "with", "about", "that", "this",
        "for", "have", "has", "had", "you", "say", "said", "tell", "told", "how", "are",
        "kas", "kad", "kur", "par", "vai", "bija", "man", "mani", "tas", "cik", "teica",
    ]

    /// How many distinct query words appear in the text.
    public static func score(query: String, in text: String) -> Int {
        let stems = Set(words(query).filter { !stopWords.contains($0) }.map(stem))
        guard !stems.isEmpty else { return 0 }
        let candidates = Set(words(text))
        return stems.filter { stem in candidates.contains { $0.hasPrefix(stem) } }.count
    }
}

public struct PersonCard: Identifiable, Hashable, Sendable {
    public var id: String { TextMatch.fold(name) }
    public var name: String
    public var facts: [String]
    public var lastSeen: Date
    public var conversationIDs: [UUID]
}

public enum Memory {
    /// People gathered from every recap, most recently mentioned first.
    public static func people(in conversations: [Conversation]) -> [PersonCard] {
        var cards: [String: PersonCard] = [:]
        for conversation in conversations.sorted(by: { $0.startedAt > $1.startedAt }) {
            for person in conversation.recap?.people ?? [] {
                let key = TextMatch.fold(person.name)
                guard !key.isEmpty else { continue }
                var card = cards[key]
                    ?? PersonCard(name: person.name, facts: [], lastSeen: conversation.startedAt, conversationIDs: [])
                let known = Set(card.facts.map(TextMatch.fold))
                card.facts += person.facts.filter { !known.contains(TextMatch.fold($0)) }
                if !card.conversationIDs.contains(conversation.id) { card.conversationIDs.append(conversation.id) }
                cards[key] = card
            }
        }
        return cards.values.sorted { ($0.lastSeen, $1.name) > ($1.lastSeen, $0.name) }
    }

    public static func search(_ query: String, in conversations: [Conversation]) -> [Conversation] {
        let trimmed = TextMatch.fold(query)
        guard !trimmed.isEmpty else { return conversations }
        return conversations
            .map { conversation -> (Conversation, Int) in
                let text = searchableText(conversation)
                let exact = TextMatch.fold(text).contains(trimmed) ? 100 : 0
                return (conversation, exact + TextMatch.score(query: query, in: text))
            }
            .filter { $0.1 > 0 }
            .sorted { ($0.1, $0.0.startedAt) > ($1.1, $1.0.startedAt) }
            .map(\.0)
    }

    static func searchableText(_ conversation: Conversation) -> String {
        [conversation.title, conversation.recap.map(recapText) ?? "", conversation.transcriptText()]
            .joined(separator: "\n")
    }

    /// The last stretch of what was said, for "what did I miss?".
    public static func rewind(_ lines: [TranscriptLine], now: TimeInterval, seconds: TimeInterval) -> [TranscriptLine] {
        lines.filter { $0.end >= now - seconds }
    }

    static func recapText(_ recap: Recap) -> String {
        var parts = ["Title: \(recap.title)", "Summary: \(recap.summary)"]
        func list(_ name: String, _ items: [String]) {
            if !items.isEmpty { parts.append("\(name):\n" + items.map { "- \($0)" }.joined(separator: "\n")) }
        }
        list("Key points", recap.keyPoints)
        list("Decisions", recap.decisions)
        list("Open questions", recap.openQuestions)
        list("Promises", recap.commitments.map { item in
            let who: String
            switch item.owner {
            case .me: who = "I promised" + (item.person.map { " \($0)" } ?? "")
            case .them: who = (item.person ?? "Someone") + " promised me"
            case .unclear: who = "Unclear who promised"
            }
            let due = item.due.map { ", due \(LocalDate.string($0, hasTime: item.dueHasTime))" } ?? ""
            return "\(who): \(item.text)\(due)\(item.isDone ? " (done)" : " (open)")"
        })
        list("Meetings", recap.meetings.filter { $0.state != .dismissed }.map { meeting in
            let when = meeting.start.map { LocalDate.string($0, hasTime: meeting.startHasTime) } ?? "no time agreed"
            return "\(meeting.title), \(when)\(meeting.state == .added ? " (in calendar)" : "")"
        })
        list("People", recap.people.map { "\($0.name): \($0.facts.joined(separator: "; "))" })
        return parts.joined(separator: "\n")
    }

    public struct Context: Sendable {
        /// Recaps, newest first. Stable between questions, so it can be cached.
        public var recaps: String
        /// Full transcripts that match this question.
        public var transcripts: String
        /// Conversations that did not fit at all.
        public var omittedCount: Int
    }

    /// Picks what the assistant reads before answering: recent recaps plus the best-matching transcripts.
    public static func context(
        for question: String, in conversations: [Conversation], recapBudget: Int = 90_000,
        transcriptBudget: Int = 60_000
    ) -> Context {
        let newestFirst = conversations.filter { !$0.lines.isEmpty || $0.recap != nil }.sorted { $0.startedAt > $1.startedAt }
        var recaps: [String] = []
        var used = 0
        var included: Set<UUID> = []
        for conversation in newestFirst {
            guard let recap = conversation.recap else { continue }
            let text = "## \(LocalDate.string(conversation.startedAt, hasTime: true))\n\(recapText(recap))"
            guard used + text.count <= recapBudget else { break }
            used += text.count
            recaps.append(text)
            included.insert(conversation.id)
        }

        let ranked = newestFirst
            .map { ($0, TextMatch.score(query: question, in: searchableText($0))) }
            .filter { $0.1 > 0 || $0.0.recap == nil }
            .sorted { ($0.1, $0.0.startedAt) > ($1.1, $1.0.startedAt) }
        var transcripts: [String] = []
        used = 0
        for (conversation, _) in ranked where !conversation.lines.isEmpty || !included.contains(conversation.id) {
            let text = "## \(LocalDate.string(conversation.startedAt, hasTime: true)) \(conversation.title)\n"
                + (conversation.lines.isEmpty ? conversation.recap.map(recapText) ?? "" : conversation.transcriptText())
            guard used + text.count <= transcriptBudget else { continue }
            used += text.count
            transcripts.append(text)
            included.insert(conversation.id)
        }
        return Context(
            recaps: recaps.joined(separator: "\n\n"), transcripts: transcripts.joined(separator: "\n\n"),
            omittedCount: newestFirst.count - included.count)
    }
}

/// Dates exchanged with the model: local wall-clock time, no zone, with or without a time.
public enum LocalDate {
    private static func formatter(_ format: String, _ zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter
    }

    public static func parse(_ text: String?, zone: TimeZone = .current) -> (date: Date, hasTime: Bool)? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"] {
            if let date = formatter(format, zone).date(from: text) { return (date, true) }
        }
        return formatter("yyyy-MM-dd", zone).date(from: text).map { ($0, false) }
    }

    public static func string(_ date: Date, hasTime: Bool, zone: TimeZone = .current) -> String {
        formatter(hasTime ? "EEEE yyyy-MM-dd HH:mm" : "EEEE yyyy-MM-dd", zone).string(from: date)
    }
}

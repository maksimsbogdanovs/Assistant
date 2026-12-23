import Foundation

public struct TranscriptLine: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Seconds of audio since listening started.
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
    /// Voice label such as "S1", set after the session ends. Display names live in `Conversation.speakerNames`.
    public var speaker: String?
    /// What the live model wrote, when the Latvian model replaced it afterwards.
    public var draft: String?

    /// Stands in for speech that no model could read, so the gap is visible.
    public static let unreadable = "[could not be transcribed]"

    /// Takes over the second, slower transcription unless it is clearly worse than the first.
    public mutating func improve(with heard: String) {
        // Whisper sometimes loops on noise. Nobody speaks faster than about 25 letters a second.
        guard !heard.isEmpty, heard != text, Double(heard.count) <= 25 * max(1, end - start) else { return }
        draft = text == Self.unreadable ? nil : text
        text = heard
    }

    public init(id: UUID = UUID(), start: TimeInterval, end: TimeInterval, text: String, speaker: String? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.text = text
        self.speaker = speaker
    }
}

public struct Commitment: Codable, Identifiable, Hashable, Sendable {
    public enum Owner: String, Codable, Sendable { case me, them, unclear }

    public var id: UUID
    public var text: String
    public var owner: Owner
    /// The other person: who I promised, or who promised me.
    public var person: String?
    public var due: Date?
    /// False when only a day was mentioned, so `due` is the start of that day.
    public var dueHasTime: Bool
    /// The words it was based on, so a misheard promise is easy to spot.
    public var quote: String?
    public var isDone: Bool

    public init(
        id: UUID = UUID(), text: String, owner: Owner, person: String? = nil, due: Date? = nil,
        dueHasTime: Bool = false, quote: String? = nil, isDone: Bool = false
    ) {
        self.id = id
        self.text = text
        self.owner = owner
        self.person = person
        self.due = due
        self.dueHasTime = dueHasTime
        self.quote = quote
        self.isDone = isDone
    }
}

public struct MeetingSuggestion: Codable, Identifiable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case suggested, added, dismissed }

    public var id: UUID
    public var title: String
    public var start: Date?
    public var startHasTime: Bool
    public var durationMinutes: Int
    public var people: [String]
    public var location: String?
    public var state: State

    public init(
        id: UUID = UUID(), title: String, start: Date? = nil, startHasTime: Bool = false,
        durationMinutes: Int = 60, people: [String] = [], location: String? = nil, state: State = .suggested
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.startHasTime = startHasTime
        self.durationMinutes = durationMinutes
        self.people = people
        self.location = location
        self.state = state
    }
}

public struct PersonMention: Codable, Hashable, Sendable {
    public var name: String
    public var facts: [String]

    public init(name: String, facts: [String]) {
        self.name = name
        self.facts = facts
    }
}

public struct Recap: Codable, Hashable, Sendable {
    public var title: String
    public var summary: String
    public var keyPoints: [String]
    public var decisions: [String]
    public var openQuestions: [String]
    public var commitments: [Commitment]
    public var meetings: [MeetingSuggestion]
    public var people: [PersonMention]

    public init(
        title: String, summary: String, keyPoints: [String] = [], decisions: [String] = [],
        openQuestions: [String] = [], commitments: [Commitment] = [], meetings: [MeetingSuggestion] = [],
        people: [PersonMention] = []
    ) {
        self.title = title
        self.summary = summary
        self.keyPoints = keyPoints
        self.decisions = decisions
        self.openQuestions = openQuestions
        self.commitments = commitments
        self.meetings = meetings
        self.people = people
    }

    /// Items the user already acted on survive a second recap; untouched ones are replaced by the new version.
    public func carryingOverHandledItems(from old: Recap?) -> Recap {
        guard let old else { return self }
        var merged = self
        let doneItems = old.commitments.filter(\.isDone)
        let handledMeetings = old.meetings.filter { $0.state != .suggested }
        let doneKeys = Set(doneItems.map { TextMatch.fold($0.text) })
        let meetingKeys = Set(handledMeetings.map { TextMatch.fold($0.title) })
        merged.commitments = doneItems + commitments.filter { !doneKeys.contains(TextMatch.fold($0.text)) }
        merged.meetings = handledMeetings + meetings.filter { !meetingKeys.contains(TextMatch.fold($0.title)) }
        return merged
    }
}

public struct Conversation: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case recorded, note }
    public enum Status: String, Codable, Sendable { case listening, needsRecap, done }

    public var id: UUID
    public var kind: Kind
    public var startedAt: Date
    public var endedAt: Date?
    public var status: Status
    public var lines: [TranscriptLine]
    public var speakerNames: [String: String]
    /// Audio positions the user marked as important.
    public var bookmarks: [TimeInterval]
    public var recap: Recap?

    public init(
        id: UUID = UUID(), kind: Kind = .recorded, startedAt: Date = Date(), endedAt: Date? = nil,
        status: Status = .listening, lines: [TranscriptLine] = [], speakerNames: [String: String] = [:],
        bookmarks: [TimeInterval] = [], recap: Recap? = nil
    ) {
        self.id = id
        self.kind = kind
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.lines = lines
        self.speakerNames = speakerNames
        self.bookmarks = bookmarks
        self.recap = recap
    }

    public var title: String {
        if let recap, !recap.title.isEmpty { return recap.title }
        guard let first = lines.first?.text, !first.isEmpty else {
            return kind == .note ? "Note" : "Conversation"
        }
        return first.count > 60 ? String(first.prefix(60)) + "…" : first
    }

    public var speakers: [String] {
        var seen: [String] = []
        for case let speaker? in lines.map(\.speaker) where !seen.contains(speaker) { seen.append(speaker) }
        return seen
    }

    public func displayName(for speaker: String) -> String {
        if let name = speakerNames[speaker], !name.isEmpty { return name }
        return "Voice " + speaker.drop(while: { !$0.isNumber })
    }

    /// `withDrafts` adds the live model's version of lines the Latvian model rewrote, as a second opinion.
    public func transcriptText(withDrafts: Bool = false) -> String {
        lines.map { line in
            let who = line.speaker.map { displayName(for: $0) + ": " } ?? ""
            let mark = bookmarks.contains { $0 >= line.start && $0 <= line.end + 10 } ? "[marked important] " : ""
            let draft = withDrafts ? line.draft.map { " [also heard as: \($0)]" } ?? "" : ""
            return "[\(Self.clock(line.start))] \(mark)\(who)\(line.text)\(draft)"
        }.joined(separator: "\n")
    }

    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

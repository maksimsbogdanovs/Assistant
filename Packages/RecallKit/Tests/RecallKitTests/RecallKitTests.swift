import Foundation
import Testing

@testable import RecallKit

private let riga = TimeZone(identifier: "Europe/Riga")!

private func conversation(_ text: String, daysAgo: Double = 0, recap: Recap? = nil) -> Conversation {
    Conversation(
        startedAt: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86_400), status: .done,
        lines: [TranscriptLine(start: 0, end: 5, text: text)], recap: recap)
}

@Suite struct MatchingTests {
    @Test func findsLatvianNamesInOtherCases() {
        #expect(TextMatch.score(query: "Jānis", in: "Es apsolīju Jānim atsūtīt līgumu") == 1)
        #expect(TextMatch.score(query: "what did Anna say about liguma", in: "Anna par līgumu") == 2)
        #expect(TextMatch.score(query: "what did you say", in: "what did you say") == 0)
    }

    @Test func searchPutsBestMatchFirst() {
        let other = conversation("Budget review with Anna")
        let match = conversation("Anna will send the budget contract", daysAgo: 3)
        #expect(Memory.search("budget contract", in: [other, match]).first?.id == match.id)
        #expect(Memory.search("holiday", in: [other, match]).isEmpty)
    }

    @Test func mergesPeopleAcrossConversations() {
        let first = conversation(
            "a", daysAgo: 5, recap: Recap(title: "", summary: "", people: [.init(name: "Jānis", facts: ["Has a dog"])]))
        let second = conversation(
            "b", recap: Recap(title: "", summary: "", people: [.init(name: "Janis", facts: ["has a dog", "Architect"])]))
        let people = Memory.people(in: [first, second])
        #expect(people.count == 1)
        #expect(people[0].facts == ["has a dog", "Architect"])
        #expect(people[0].conversationIDs == [second.id, first.id])
    }
}

@Suite struct ContextTests {
    @Test func reportsWhatDidNotFit() {
        let long = String(repeating: "word ", count: 100)
        let all = (0..<5).map { conversation("x", daysAgo: Double($0), recap: Recap(title: "T\($0)", summary: long)) }
        let context = Memory.context(for: "nothing", in: all, recapBudget: 1_200, transcriptBudget: 100)
        #expect(context.omittedCount == 3)
        #expect(context.recaps.contains("T0") && !context.recaps.contains("T4"))
    }

    @Test func includesTranscriptsWithoutRecap() {
        let context = Memory.context(for: "anything", in: [conversation("not summarised yet")])
        #expect(context.transcripts.contains("not summarised yet"))
        #expect(context.omittedCount == 0)
    }

    @Test func rewindKeepsLinesStillInWindow() {
        let lines = [(0.0, 10.0), (50, 65), (90, 95)].map { TranscriptLine(start: $0.0, end: $0.1, text: "x") }
        #expect(Memory.rewind(lines, now: 100, seconds: 40).map(\.start) == [50, 90])
    }
}

@Suite struct SpeechTests {
    private func cutter() -> UtteranceCutter {
        UtteranceCutter(sampleRate: 1_600, maxSeconds: 10, searchSeconds: 4, idleSeconds: 1)
    }

    @Test func cutsBetweenStartAndEnd() {
        var cutter = cutter()
        #expect(cutter.add(Array(repeating: 1, count: 1_000), event: .started(at: 500)).isEmpty)
        let out = cutter.add(Array(repeating: 1, count: 1_000), event: .ended(at: 1_800))
        #expect(out.count == 1)
        #expect(out[0].startSample == 500 && out[0].endSample == 1_800)
        #expect(cutter.finish() == nil)
    }

    @Test func splitsLongSpeechAtTheQuietPoint() {
        var cutter = cutter()
        var audio = Array(repeating: Float(1), count: 16_000)
        for index in 12_000..<14_000 { audio[index] = 0 }
        let out = cutter.add(audio, event: .started(at: 0))
        #expect(out.count == 1)
        #expect((12_000...14_000).contains(out[0].endSample))
        let rest = cutter.finish()
        #expect(rest?.startSample == out[0].endSample)
        #expect(rest?.endSample == 16_000)
    }

    @Test func losesNoAudioAcrossManyChunks() {
        var cutter = cutter()
        var total = 0
        for index in 0..<100 {
            for part in cutter.add(Array(repeating: 1, count: 500), event: index == 0 ? .started(at: 0) : .none) {
                #expect(part.startSample == total)
                total = part.endSample
            }
        }
        #expect(cutter.finish()?.startSample == total)
        #expect(cutter.totalSamples == 50_000)
    }

    @Test func silenceIsNotKept() {
        var cutter = cutter()
        for _ in 0..<50 { #expect(cutter.add(Array(repeating: 0, count: 500), event: .none).isEmpty) }
        let out = cutter.add([1, 1], event: .started(at: 0))
        #expect(out.isEmpty)
        #expect(cutter.finish()!.samples.count <= 1_602)
    }

    @Test func assignsVoicesByOverlap() {
        let lines = [(0.0, 4.0), (5, 9), (20, 21)].map { TranscriptLine(start: $0.0, end: $0.1, text: "x") }
        let spans = [
            VoiceSpan(label: "b", start: 0, end: 3), VoiceSpan(label: "a", start: 3, end: 10),
        ]
        #expect(SpeakerAssignment.assign(spans, to: lines).map(\.speaker) == ["S1", "S2", nil])
    }
}

@Suite struct DateTests {
    @Test func parsesModelDates() {
        let timed = LocalDate.parse("2026-12-24T15:30", zone: riga)
        #expect(timed?.hasTime == true)
        #expect(LocalDate.string(timed!.date, hasTime: true, zone: riga) == "Thursday 2026-12-24 15:30")
        #expect(LocalDate.parse("2026-12-24", zone: riga)?.hasTime == false)
        #expect(LocalDate.parse("next week", zone: riga) == nil)
        #expect(LocalDate.parse(nil) == nil)
    }
}

@Suite struct ReminderTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = riga
        return calendar
    }
    private func date(_ text: String) -> Date { LocalDate.parse(text, zone: riga)!.date }

    @Test func plansDueAndDailyReminders() {
        let items = [
            Commitment(text: "Send contract", owner: .me, person: "Anna", due: date("2026-12-24"), dueHasTime: false),
            Commitment(text: "Call back", owner: .them, due: date("2026-12-23T15:00"), dueHasTime: true),
            Commitment(text: "Old", owner: .me, due: date("2026-12-01"), isDone: true),
        ]
        let source = conversation("x", recap: Recap(title: "", summary: "", commitments: items))
        let plan = ReminderPlanner.plan(for: [source], now: date("2026-12-22T10:00"), calendar: calendar)
        #expect(plan[0].fireDate == date("2026-12-23T14:00"))
        #expect(plan[1].fireDate == date("2026-12-24T09:00"))
        #expect(plan[1].title == "You promised Anna")
        let briefs = plan.filter { $0.id.hasPrefix("brief") }
        #expect(briefs.count == 6)
        #expect(briefs[0].fireDate == date("2026-12-23T08:30"))
        #expect(briefs[0].title == "1 open promise")
    }
}

@Suite struct AssistantTests {
    private let assistant = Assistant(apiKey: "test", myName: "Max")

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
    }

    @Test func recapRequestHasSchemaAndTranscript() throws {
        let request = try assistant.recapRequest(conversation("Es atsūtīšu rīt"), knownPeople: ["Jānis"])
        let json = try body(request)
        #expect(json["model"] as? String == "claude-opus-5-6")
        #expect(json["temperature"] == nil && json["thinking"] == nil)
        let output = try #require(json["output_config"] as? [String: Any])
        #expect((output["format"] as? [String: Any])?["type"] as? String == "json_schema")
        let messages = try #require(json["messages"] as? [[String: Any]])
        let text = try #require(messages[0]["content"] as? String)
        #expect(text.contains("Es atsūtīšu rīt") && text.contains("Jānis"))
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test")
    }

    @Test func missingKeyFailsBeforeSending() {
        #expect(throws: AssistantError.missingKey) {
            try Assistant(apiKey: "").catchUpRequest([])
        }
    }

    @Test func readsLastTextBlock() throws {
        let reply = #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"hi"}]}"#
        #expect(try Assistant.parseReply(status: 200, data: Data(reply.utf8)) == "hi")
    }

    @Test(arguments: [
        (200, #"{"stop_reason":"refusal","content":[]}"#, AssistantError.declined),
        (200, #"{"stop_reason":"max_tokens","content":[{"type":"text","text":"{"}]}"#, .unusable),
        (200, #"{"stop_reason":"schema_enforcement_failed","content":[]}"#, .unusable),
        (401, "{}", .badKey), (529, "", .busy), (429, "{}", .busy),
        (400, #"{"error":{"message":"Your credit balance is too low"}}"#, .noCredit),
    ])
    func mapsFailures(status: Int, reply: String, expected: AssistantError) {
        #expect(throws: expected) { try Assistant.parseReply(status: status, data: Data(reply.utf8)) }
    }

    @Test func parsesRecap() throws {
        let text = """
            {"title":"Līgums","summary":"s","key_points":["k"],"decisions":[],"open_questions":[],
             "commitments":[{"text":"Send it","owner":"me","person":"Anna","due":"2026-12-24","quote":null}],
             "meetings":[{"title":"Call","start":"2026-12-23T10:00","duration_minutes":null,"people":["Anna"],"location":null}],
             "people":[{"name":"Anna","facts":["Lawyer"]}]}
            """
        let recap = try Assistant.parseRecap(text, zone: riga)
        #expect(recap.commitments[0].due != nil && !recap.commitments[0].dueHasTime)
        #expect(recap.meetings[0].durationMinutes == 60 && recap.meetings[0].startHasTime)
        #expect(throws: AssistantError.unusable) { try Assistant.parseRecap("{}") }
    }

    @Test func handledItemsSurviveNewRecap() {
        let old = Recap(
            title: "", summary: "",
            commitments: [.init(text: "Send it", owner: .me, isDone: true), .init(text: "Stale", owner: .me)],
            meetings: [.init(title: "Call", state: .added)])
        let new = Recap(
            title: "n", summary: "",
            commitments: [.init(text: "send it", owner: .me), .init(text: "New", owner: .me)],
            meetings: [.init(title: "Call")])
        let merged = new.carryingOverHandledItems(from: old)
        #expect(merged.commitments.map(\.text) == ["Send it", "New"])
        #expect(merged.meetings.map(\.state) == [.added])
    }
}

@Suite struct SharingTests {
    @Test func recapTextHasPromisesButNoPrivateFacts() throws {
        let conversation = Conversation(
            recap: Recap(
                title: "Tāme", summary: "Agreed.", keyPoints: ["Oak"],
                commitments: [
                    .init(text: "Send it", owner: .me, person: "Jānis"),
                    .init(text: "Bring samples", owner: .them, person: "Jānis", isDone: true),
                ],
                meetings: [.init(title: "Visit", location: "Rīga"), .init(title: "Gone", state: .dismissed)],
                people: [.init(name: "Jānis", facts: ["Has a daughter"])]))
        let text = try #require(conversation.recapText())
        #expect(text.contains("I promised\n- Send it (to Jānis)"))
        #expect(text.contains("Promised to me\n- Bring samples (from Jānis), done"))
        #expect(text.contains("- Visit, no time agreed, Rīga"))
        #expect(!text.contains("Gone") && !text.contains("daughter") && !text.contains("Decisions"))
        #expect(Conversation().recapText() == nil)
    }

    @Test func mailLinkKeepsSpecialCharacters() throws {
        let body = "Tāme & līgums + 50%?\nJā"
        let url = try #require(Mail.link(to: " me+x@example.com ", subject: "A & B", body: body))
        #expect(url.absoluteString.hasPrefix("mailto:me%2Bx@example.com?subject=A%20%26%20B&body="))
        let encoded = try #require(url.absoluteString.components(separatedBy: "body=").last)
        #expect(encoded.removingPercentEncoding == "Tāme & līgums + 50%?\r\nJā")
        #expect(!encoded.contains("&") && !encoded.contains("+"))
    }
}

@Suite struct LatvianPassTests {
    @Test func secondListenReplacesTextAndKeepsDraft() {
        var line = TranscriptLine(start: 0, end: 4, text: "labi es atsuti")
        line.improve(with: "Labi, es atsūtīšu.")
        #expect(line.text == "Labi, es atsūtīšu." && line.draft == "labi es atsuti")
        let conversation = Conversation(lines: [line])
        #expect(!conversation.transcriptText().contains("also heard"))
        #expect(conversation.transcriptText(withDrafts: true).hasSuffix("[also heard as: labi es atsuti]"))
    }

    @Test func badSecondListenIsIgnored() {
        var line = TranscriptLine(start: 0, end: 2, text: "Jā, labi")
        line.improve(with: "")
        line.improve(with: String(repeating: "paldies ", count: 40))
        #expect(line.text == "Jā, labi" && line.draft == nil)
        line.text = TranscriptLine.unreadable
        line.improve(with: "Nē")
        #expect(line.text == "Nē" && line.draft == nil)
    }

    @Test func oldFilesWithoutDraftStillOpen() throws {
        let old = #"{"id":"6F1B2C3D-0000-4000-8000-000000000001","start":0,"end":1,"text":"Jā"}"#
        #expect(try JSONDecoder().decode(TranscriptLine.self, from: Data(old.utf8)).draft == nil)
    }
}

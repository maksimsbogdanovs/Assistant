import Foundation

extension Conversation {
    /// The recap as plain text for email, Notes and messages. Facts about people are private memory and stay out.
    public func recapText() -> String? {
        guard let recap else { return nil }
        func when(_ date: Date, _ hasTime: Bool) -> String {
            date.formatted(date: .complete, time: hasTime ? .shortened : .omitted)
        }
        var parts = [startedAt.formatted(date: .complete, time: .shortened), recap.summary]
        func section(_ title: String, _ items: [String]) {
            if !items.isEmpty { parts.append(title + "\n" + items.map { "- " + $0 }.joined(separator: "\n")) }
        }
        func promises(_ owner: Commitment.Owner, _ link: String) -> [String] {
            recap.commitments.filter { $0.owner == owner }.map { item in
                let who = item.person.map { " (\(link)\($0))" } ?? ""
                let due = item.due.map { ", due " + when($0, item.dueHasTime) } ?? ""
                return item.text + who + due + (item.isDone ? ", done" : "")
            }
        }
        section("I promised", promises(.me, "to "))
        section("Promised to me", promises(.them, "from "))
        section("Promised, not clear by whom", promises(.unclear, "with "))
        section(
            "Meetings",
            recap.meetings.filter { $0.state != .dismissed }.map { meeting in
                let time = meeting.start.map { when($0, meeting.startHasTime) } ?? "no time agreed"
                return ([meeting.title, time] + [meeting.location].compactMap { $0 }).joined(separator: ", ")
            })
        section("Key points", recap.keyPoints)
        section("Decisions", recap.decisions)
        section("Still open", recap.openQuestions)
        return parts.joined(separator: "\n\n")
    }
}

public enum Mail {
    /// Opens a filled-in message in the user's mail app. Nothing is sent until they press Send there.
    public static func link(to address: String, subject: String, body: String) -> URL? {
        // Only unreserved characters stay as they are, so "&", "+" and "ā" survive every mail app.
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String, _ allowed: CharacterSet) -> String {
            text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        let to = encode(
            address.trimmingCharacters(in: .whitespacesAndNewlines), safe.union(CharacterSet(charactersIn: "@")))
        let lines = body.replacingOccurrences(of: "\n", with: "\r\n")
        return URL(string: "mailto:\(to)?subject=\(encode(subject, safe))&body=\(encode(lines, safe))")
    }
}

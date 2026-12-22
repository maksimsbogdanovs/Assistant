import Foundation

public struct PlannedReminder: Equatable, Sendable {
    public var id: String
    public var fireDate: Date
    public var title: String
    public var body: String
}

public enum ReminderPlanner {
    /// Works out every notification to schedule. iOS keeps at most 64 pending, so this stays below that.
    public static func plan(
        for conversations: [Conversation], now: Date, calendar: Calendar = .current, briefHour: Int = 8,
        dailyBrief: Bool = true
    ) -> [PlannedReminder] {
        let open = openCommitments(in: conversations)
        var reminders: [PlannedReminder] = open.compactMap { item in
            guard let due = item.due else { return nil }
            let fire = item.dueHasTime
                ? due.addingTimeInterval(-3600)
                : calendar.date(bySettingHour: 9, minute: 0, second: 0, of: due) ?? due
            guard fire > now else { return nil }
            let title: String
            switch item.owner {
            case .me: title = item.person.map { "You promised \($0)" } ?? "You promised"
            case .them: title = "\(item.person ?? "Someone") promised you"
            case .unclear: title = "Promise due"
            }
            return PlannedReminder(id: "promise-\(item.id)", fireDate: fire, title: title, body: item.text)
        }
        reminders = Array(reminders.sorted { $0.fireDate < $1.fireDate }.prefix(50))

        let mine = open.filter { $0.owner != .them }
        guard dailyBrief, !mine.isEmpty else { return reminders }
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                let fire = calendar.date(bySettingHour: briefHour, minute: 30, second: 0, of: day), fire > now
            else { continue }
            let shown = mine.prefix(3).map { item in
                "• \(item.text)" + (item.person.map { " (\($0))" } ?? "")
            }
            let more = mine.count > 3 ? ["+ \(mine.count - 3) more"] : []
            reminders.append(
                PlannedReminder(
                    id: "brief-\(offset)", fireDate: fire,
                    title: mine.count == 1 ? "1 open promise" : "\(mine.count) open promises",
                    body: (shown + more).joined(separator: "\n")))
        }
        return reminders
    }

    /// Open promises, soonest due first, undated ones last.
    public static func openCommitments(in conversations: [Conversation]) -> [Commitment] {
        conversations.flatMap { $0.recap?.commitments ?? [] }.filter { !$0.isDone }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }
}

import EventKit
import Foundation
import RecallKit
import Security
import UserNotifications

enum Keychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "claude-api-key",
        kSecAttrAccount as String: "default",
    ]

    static func read() -> String {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard !key.isEmpty else { return true }
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

/// Setting names shared by the settings screen and the code that reads them.
enum Preference {
    static let model = "model"
    static let language = "recapLanguage"
    static let myName = "myName"
    static let myEmail = "myEmail"
    static let dailyBrief = "dailyBrief"
    static let briefHour = "briefHour"
    static let keepDays = "keepTranscriptDays"
    static let onboarded = "onboarded"

    static func assistant() -> Assistant {
        let defaults = UserDefaults.standard
        return Assistant(
            apiKey: Keychain.read(), model: AssistantModel(rawValue: defaults.string(forKey: model) ?? "") ?? .opus,
            language: defaults.string(forKey: language) ?? "", myName: defaults.string(forKey: myName) ?? "")
    }
}

/// One file per conversation, stored only on this phone.
struct ConversationFiles {
    let folder: URL

    init(folder: URL = .applicationSupportDirectory.appending(path: "Conversations")) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func url(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }

    func load() -> [Conversation] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Conversation.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func save(_ conversation: Conversation) throws {
        // Readable while the phone is locked, because listening continues then.
        try JSONEncoder().encode(conversation)
            .write(to: url(conversation.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func delete(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }
}

enum Notifications {
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func reschedule(for conversations: [Conversation]) {
        let defaults = UserDefaults.standard
        let plan = ReminderPlanner.plan(
            for: conversations, now: Date(), briefHour: defaults.object(forKey: Preference.briefHour) as? Int ?? 8,
            dailyBrief: defaults.object(forKey: Preference.dailyBrief) as? Bool ?? true)
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        for reminder in plan {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            center.add(
                UNNotificationRequest(
                    identifier: reminder.id, content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    static func tell(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

@MainActor
enum CalendarService {
    private static let store = EKEventStore()

    struct Busy: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func requestAccess() async throws {
        guard try await store.requestFullAccessToEvents() else {
            throw Busy(message: "Allow calendar access in the iPhone Settings app, under Apps, Recall.")
        }
    }

    static func conflicts(from start: Date, minutes: Int) -> [String] {
        let end = start.addingTimeInterval(TimeInterval(minutes * 60))
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { !$0.isAllDay && $0.startDate < end && $0.endDate > start }
            .map { "\($0.title ?? "Event"), \($0.startDate.formatted(date: .omitted, time: .shortened))" }
    }

    static func add(_ meeting: MeetingSuggestion, start: Date, note: String) throws {
        let event = EKEvent(eventStore: store)
        event.title = meeting.title
        event.startDate = start
        event.endDate = start.addingTimeInterval(TimeInterval(meeting.durationMinutes * 60))
        event.location = meeting.location
        event.notes = note
        event.calendar = store.defaultCalendarForNewEvents
        event.addAlarm(EKAlarm(relativeOffset: -15 * 60))
        try store.save(event, span: .thisEvent)
    }
}

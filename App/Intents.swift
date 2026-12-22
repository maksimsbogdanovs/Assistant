import AppIntents
import RecallKit

struct StartListeningIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Listening"
    static let description = IntentDescription("Starts transcribing the conversation around you.")
    // iOS only lets an app turn the microphone on while it is on screen.
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        AppModel.shared.tab = .listen
        Task { await AppModel.shared.startListening() }
        return .result()
    }
}

struct StopListeningIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Listening"
    static let description = IntentDescription("Stops listening and writes the recap.")

    @MainActor func perform() async throws -> some IntentResult {
        Task { await AppModel.shared.stopListening() }
        return .result()
    }
}

struct RewindIntent: AppIntent {
    static let title: LocalizedStringResource = "What Did I Miss"
    static let description = IntentDescription("Shows what was said in the last moments.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        AppModel.shared.tab = .listen
        AppModel.shared.showRewind = AppModel.shared.live != nil
        return .result()
    }
}

struct OpenPromisesIntent: AppIntent {
    static let title: LocalizedStringResource = "My Promises"
    static let description = IntentDescription("Reads out what you have promised.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let mine = ReminderPlanner.openCommitments(in: AppModel.shared.conversations).filter { $0.owner != .them }
        guard !mine.isEmpty else { return .result(dialog: "You have no open promises.") }
        let list = mine.prefix(5).map { $0.text + ($0.person.map { " (\($0))" } ?? "") }.joined(separator: ". ")
        return .result(dialog: "\(mine.count) open: \(list)")
    }
}

struct AskMemoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask My Memory"
    static let description = IntentDescription("Answers a question from your past conversations.")

    @Parameter(title: "Question", requestValueDialog: "What do you want to remember?")
    var question: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let answer = try await Preference.assistant()
            .ask([ChatTurn(role: .user, text: question)], conversations: AppModel.shared.conversations)
        return .result(dialog: "\(answer)")
    }
}

struct RememberIntent: AppIntent {
    static let title: LocalizedStringResource = "Remember This"
    static let description = IntentDescription("Saves a quick note, such as a name or a promise.")

    @Parameter(title: "Note", requestValueDialog: "What should I remember?")
    var note: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        await AppModel.shared.addNote(note)
        return .result(dialog: "I'll remember that.")
    }
}

struct RecallShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartListeningIntent(), phrases: ["Start listening with \(.applicationName)"],
            shortTitle: "Start Listening", systemImageName: "waveform")
        AppShortcut(
            intent: StopListeningIntent(), phrases: ["Stop listening with \(.applicationName)"],
            shortTitle: "Stop Listening", systemImageName: "stop.fill")
        AppShortcut(
            intent: RewindIntent(), phrases: ["What did I miss in \(.applicationName)"],
            shortTitle: "What Did I Miss", systemImageName: "gobackward")
        AppShortcut(
            intent: OpenPromisesIntent(), phrases: ["What did I promise in \(.applicationName)"],
            shortTitle: "My Promises", systemImageName: "checklist")
        AppShortcut(
            intent: AskMemoryIntent(), phrases: ["Ask \(.applicationName)"],
            shortTitle: "Ask My Memory", systemImageName: "bubble.left")
        AppShortcut(
            intent: RememberIntent(), phrases: ["Remember this with \(.applicationName)"],
            shortTitle: "Remember This", systemImageName: "plus.bubble")
    }
}

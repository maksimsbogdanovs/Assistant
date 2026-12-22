#if DEBUG
import RecallKit
import SwiftUI

/// Made-up conversations for looking at the screens in the simulator: launch with `-demo YES -tab promises`.
enum DemoData {
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "demo") }

    static var startTab: AppModel.Tab? {
        switch UserDefaults.standard.string(forKey: "tab") {
        case "memory": .memory
        case "promises": .promises
        case "people": .people
        case "ask": .ask
        default: nil
        }
    }

    static var conversations: [Conversation] {
        let day: TimeInterval = 86_400
        let today = Calendar.current.startOfDay(for: Date())
        return [
            Conversation(
                startedAt: today.addingTimeInterval(-day + 50_000), status: .done,
                lines: [
                    .init(start: 2, end: 6, text: "Labi, tad es atsūtīšu tāmi līdz piektdienai.", speaker: "S1"),
                    .init(start: 7, end: 12, text: "Perfect, and let's meet on Monday at ten.", speaker: "S2"),
                ],
                speakerNames: ["S1": "Max"],
                recap: Recap(
                    title: "Kitchen renovation with Jānis",
                    summary: "You and Jānis agreed on the oak worktop and a start in mid-January. He needs the estimate before he can book the crew.",
                    keyPoints: ["The crew is free from 18 January", "Oak costs about €400 more than laminate"],
                    decisions: ["Oak worktop"], openQuestions: ["Who removes the old tiles?"],
                    commitments: [
                        .init(text: "Send the estimate", owner: .me, person: "Jānis", due: today.addingTimeInterval(2 * day), quote: "es atsūtīšu tāmi līdz piektdienai"),
                        .init(text: "Bring worktop samples", owner: .them, person: "Jānis", due: today.addingTimeInterval(5 * day)),
                    ],
                    meetings: [.init(title: "Site visit with Jānis", start: today.addingTimeInterval(5 * day + 36_000), startHasTime: true, people: ["Jānis"])],
                    people: [.init(name: "Jānis", facts: ["Runs a renovation crew", "His daughter Elza started school this year"])])),
            Conversation(
                startedAt: today.addingTimeInterval(-3 * day), status: .done,
                lines: [.init(start: 0, end: 4, text: "I'll introduce you to the accountant.")],
                recap: Recap(
                    title: "Coffee with Anna", summary: "Anna is opening a second bakery in Cēsis and is looking for an accountant.",
                    commitments: [.init(text: "Introduce Anna to your accountant", owner: .me, person: "Anna", due: today.addingTimeInterval(-day))],
                    people: [.init(name: "Anna", facts: ["Owns a bakery, opening a second one in Cēsis"])])),
        ]
    }
}

/// Opens one screen directly, so each can be photographed without tapping.
struct DemoScreen: View {
    var body: some View {
        switch UserDefaults.standard.string(forKey: "tab") {
        case "recap": NavigationStack { ConversationView(id: AppModel.shared.conversations[0].id) }
        case "live": NavigationStack { LiveView(conversation: AppModel.shared.conversations[0]) }
        case "settings": SettingsView()
        case "welcome": WelcomeView()
        default: MainView()
        }
    }
}
#endif

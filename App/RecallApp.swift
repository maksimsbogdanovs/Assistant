import SwiftUI

@main
struct RecallApp: App {
    @State private var model = AppModel.shared
    @AppStorage(Preference.onboarded) private var onboarded = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if DemoData.isEnabled { DemoScreen() } else if onboarded { MainView() } else { WelcomeView() }
                #else
                if onboarded { MainView() } else { WelcomeView() }
                #endif
            }
            .environment(model)
            .alert("Recall", isPresented: .init(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
                Button("OK") {}
            } message: {
                Text(model.alert ?? "")
            }
            .onChange(of: scenePhase, initial: true) {
                if scenePhase == .active { Task { await model.finishPendingRecaps() } }
            }
        }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Listen", systemImage: "waveform", value: AppModel.Tab.listen) { ListenView() }
            Tab("Memory", systemImage: "clock.arrow.circlepath", value: AppModel.Tab.memory) { MemoryView() }
            Tab("Promises", systemImage: "checklist", value: AppModel.Tab.promises) { PromisesView() }
            Tab("People", systemImage: "person.2", value: AppModel.Tab.people) { PeopleView() }
            Tab("Ask", systemImage: "bubble.left.and.text.bubble.right", value: AppModel.Tab.ask) { AskView() }
        }
        #if DEBUG
        .onAppear { if let tab = DemoData.startTab { model.tab = tab } }
        #endif
    }
}

struct WelcomeView: View {
    @AppStorage(Preference.onboarded) private var onboarded = false
    @AppStorage(Preference.myName) private var myName = ""
    @State private var key = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Recall listens when you ask it to, then writes down names, promises and meetings for you.")
                }
                Section("Your name") {
                    TextField("So recaps know who you are", text: $myName).textContentType(.givenName)
                }
                Section {
                    SecureField("sk-ant-…", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text("Claude API key")
                } footer: {
                    Text("Create one at platform.claude.com. It is kept in this iPhone's keychain. You can add it later.")
                }
                Section("What happens to your conversations") {
                    Label("Audio stays on this iPhone and is deleted once it is written down.", systemImage: "iphone")
                    Label("The text is sent to Anthropic's Claude to write recaps and answer questions.", systemImage: "cloud")
                    Label("Tell people before you listen. In many places that is the law.", systemImage: "person.wave.2")
                }
            }
            .navigationTitle("Recall")
            .safeAreaInset(edge: .bottom) {
                Button {
                    Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
                    Task {
                        _ = await Notifications.requestPermission()
                        onboarded = true
                    }
                } label: {
                    Text("Get started").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).padding()
            }
        }
    }
}

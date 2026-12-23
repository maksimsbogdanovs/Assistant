import CoreTransferable
import RecallKit
import RecallSpeech
import SwiftUI
import UniformTypeIdentifiers

struct Backup: Transferable {
    let conversations: [Conversation]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { try JSONEncoder().encode($0.conversations) }
            .suggestedFileName("Recall backup.json")
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Preference.myName) private var myName = ""
    @AppStorage(Preference.myEmail) private var myEmail = ""
    @AppStorage(Preference.model) private var aiModel = AssistantModel.opus.rawValue
    @AppStorage(Preference.language) private var language = ""
    @AppStorage(Preference.dailyBrief) private var dailyBrief = true
    @AppStorage(Preference.briefHour) private var briefHour = 8
    @AppStorage(Preference.keepDays) private var keepDays = 0
    @State private var key = Keychain.read()
    @State private var importing = false
    @State private var confirmDelete = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Your name", text: $myName)
                    TextField("Your email", text: $myEmail)
                        .keyboardType(.emailAddress).textContentType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text("You")
                } footer: {
                    Text("Email recap addresses the message to you. You can change it before sending.")
                }
                Section {
                    SecureField("Claude API key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("AI model", selection: $aiModel) {
                        Text("Opus 5.6, best").tag(AssistantModel.opus.rawValue)
                        Text("Sonnet 5.6, half the price").tag(AssistantModel.sonnet.rawValue)
                    }
                    Picker("Write recaps in", selection: $language) {
                        Text("Language spoken").tag("")
                        Text("English").tag("English")
                        Text("Latvian").tag("Latvian")
                    }
                } header: {
                    Text("Recaps")
                } footer: {
                    Text("Text from your conversations is sent to Anthropic, which bills your API account and keeps the text for up to 30 days. Audio is never sent.")
                }
                Section {
                    if let done = model.latvianDownload {
                        ProgressView(value: done) { Text("Downloading, \(Int(done * 100))%") }
                    } else if model.hasLatvian {
                        Label("Latvian model is on", systemImage: "checkmark")
                        Button("Remove it", role: .destructive) { model.removeLatvian() }
                    } else {
                        Button("Download, \(LatvianModel.megabytes) MB") { Task { await model.downloadLatvian() } }
                    }
                } header: {
                    Text("Better Latvian")
                } footer: {
                    Text("After you stop, a model trained on Latvian listens to the recording again on this iPhone. Recaps take longer. Keep Recall open while it downloads or works. Model by AiLab.lv, University of Latvia.")
                }
                Section("Reminders") {
                    Toggle("Morning list of promises", isOn: $dailyBrief)
                    if dailyBrief {
                        Picker("Time", selection: $briefHour) {
                            ForEach(5..<12, id: \.self) { Text("\($0):30").tag($0) }
                        }
                    }
                }
                Section {
                    Picker("Keep transcripts", selection: $keepDays) {
                        Text("Always").tag(0)
                        Text("30 days").tag(30)
                        Text("90 days").tag(90)
                        Text("1 year").tag(365)
                    }
                    ShareLink("Save a backup", item: Backup(conversations: model.conversations), preview: SharePreview("Recall backup"))
                    Button("Restore a backup") { importing = true }
                    Button("Delete everything", role: .destructive) { confirmDelete = true }
                } header: {
                    Text("Your data")
                } footer: {
                    Text(message ?? "Recaps stay when old transcripts are removed. Deleting the app deletes your data, so save a backup first.")
                }
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onDisappear {
                Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
                Notifications.reschedule(for: model.conversations)
                Task { await model.finishPendingRecaps() }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let allowed = url.startAccessingSecurityScopedResource()
                    defer { if allowed { url.stopAccessingSecurityScopedResource() } }
                    try model.importBackup(Data(contentsOf: url))
                    message = "Backup restored."
                } catch {
                    message = "That file could not be restored."
                }
            }
            .confirmationDialog("Delete all conversations?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive) { model.deleteEverything() }
            } message: {
                Text("Recaps, promises and people are deleted too. This cannot be undone.")
            }
        }
    }
}

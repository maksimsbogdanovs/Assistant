import RecallKit
import SwiftUI

struct MemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    private var results: [Conversation] {
        Memory.search(query, in: model.conversations.filter { $0.id != model.liveID })
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(results) { conversation in
                    NavigationLink(value: conversation.id) { ConversationRow(conversation: conversation) }
                }
                .onDelete { offsets in offsets.map { results[$0].id }.forEach(model.delete) }
            }
            .navigationTitle("Memory")
            .navigationDestination(for: UUID.self) { ConversationView(id: $0) }
            .searchable(text: $query, prompt: "Names, topics, words")
            .overlay {
                if results.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView(
                            "No conversations yet", systemImage: "waveform",
                            description: Text("Start listening, or write a note."))
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
        }
    }
}

struct ConversationRow: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(conversation.title).font(.headline).lineLimit(2)
            Text(conversation.startedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline).foregroundStyle(.secondary)
            if let done = model.improving[conversation.id] {
                Text("Improving the Latvian, \(Int(done * 100))%").font(.subheadline).foregroundStyle(.secondary)
            } else if model.recapping.contains(conversation.id) {
                Text("Writing recap…").font(.subheadline).foregroundStyle(.secondary)
            } else if conversation.status == .needsRecap {
                Text("Recap not written yet").font(.subheadline).foregroundStyle(.orange)
            } else if let summary = conversation.recap?.summary {
                Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

struct ConversationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(Preference.myEmail) private var myEmail = ""
    let id: UUID
    @State private var renaming: String?
    @State private var newName = ""
    @State private var adding: MeetingSuggestion?
    @State private var confirmDelete = false

    var body: some View {
        if let conversation = model.conversation(id) {
            List {
                if let recap = conversation.recap { recapSections(recap) }
                recapStatus(conversation)
                transcript(conversation)
            }
            .navigationTitle(conversation.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu("Send", systemImage: "square.and.arrow.up") {
                    if let text = conversation.recapText() {
                        Button("Email recap", systemImage: "envelope") { email(conversation.title, text) }
                        ShareLink(item: conversation.title + "\n\n" + text, subject: Text(conversation.title)) {
                            Label("Notes and other apps", systemImage: "square.and.arrow.up")
                        }
                    }
                    if !conversation.lines.isEmpty {
                        ShareLink(item: conversation.transcriptText(), subject: Text(conversation.title)) {
                            Label("Share transcript", systemImage: "text.quote")
                        }
                    }
                }
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Write recap again", systemImage: "arrow.clockwise") { Task { await model.makeRecap(id) } }
                        .disabled(conversation.lines.isEmpty || model.recapping.contains(id) || model.improving[id] != nil)
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
            }
            .confirmationDialog("Delete this conversation?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    dismiss()
                    model.delete(id)
                }
            } message: {
                Text("Its recap and promises are deleted too.")
            }
            .alert("Who is this?", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let speaker = renaming { model.update(id) { $0.speakerNames[speaker] = newName } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enter your own name for your voice. Write the recap again afterwards to sort out who promised what.")
            }
            .sheet(item: $adding) { AddMeetingView(meeting: $0, conversationID: id) }
        }
    }

    private func email(_ subject: String, _ body: String) {
        guard let url = Mail.link(to: myEmail, subject: subject, body: body) else { return }
        openURL(url) { opened in
            if !opened { model.alert = "No mail app could be opened. Set one up on this iPhone, or use Notes and other apps." }
        }
    }

    @ViewBuilder private func recapStatus(_ conversation: Conversation) -> some View {
        if let done = model.improving[id] {
            Section {
                ProgressView(value: done) { Text("Improving the Latvian") }
                Button("Skip and write the recap now") { model.skipImproving(id) }
            } footer: {
                Text("Keep Recall open. It pauses while you are in another app.")
            }
        } else if model.recapping.contains(id) {
            HStack(spacing: 12) {
                ProgressView()
                Text("Writing recap…").foregroundStyle(.secondary)
            }
        } else if let error = model.recapErrors[id] {
            Section {
                Text(error)
                Button("Try again") { Task { await model.makeRecap(id) } }
            }
        } else if conversation.recap == nil {
            Button("Write recap") { Task { await model.makeRecap(id) } }
        }
    }

    @ViewBuilder private func recapSections(_ recap: Recap) -> some View {
        Section { Text(recap.summary) }
        if !recap.commitments.isEmpty {
            Section("Promises") {
                ForEach(recap.commitments) { CommitmentRow(item: $0, conversationID: id) }
            }
        }
        let meetings = recap.meetings.filter { $0.state != .dismissed }
        if !meetings.isEmpty {
            Section("Meetings") { ForEach(meetings) { meetingRow($0) } }
        }
        if !recap.people.isEmpty {
            Section("People") {
                ForEach(recap.people, id: \.self) { person in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.name).font(.headline)
                        ForEach(person.facts, id: \.self) { Text($0).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        textSection("Key points", recap.keyPoints)
        textSection("Decisions", recap.decisions)
        textSection("Still open", recap.openQuestions)
    }

    @ViewBuilder private func textSection(_ title: LocalizedStringKey, _ items: [String]) -> some View {
        if !items.isEmpty { Section(title) { ForEach(items, id: \.self) { Text($0) } } }
    }

    private func meetingRow(_ meeting: MeetingSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(meeting.title).font(.headline)
            Text(meeting.start.map { dayText($0, hasTime: meeting.startHasTime) } ?? "No time agreed")
                .font(.subheadline).foregroundStyle(.secondary)
            if meeting.state == .added {
                Label("In your calendar", systemImage: "checkmark").font(.subheadline)
            } else {
                HStack {
                    Button("Add to calendar") { adding = meeting }.buttonStyle(.borderedProminent)
                    Button("Dismiss") { model.setMeeting(meeting, to: .dismissed, in: id) }.buttonStyle(.bordered)
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder private func transcript(_ conversation: Conversation) -> some View {
        if !conversation.lines.isEmpty {
            Section(conversation.kind == .note ? "Your note" : "Transcript") {
                ForEach(conversation.lines) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        if let speaker = line.speaker {
                            Button(conversation.displayName(for: speaker)) {
                                newName = conversation.speakerNames[speaker] ?? ""
                                renaming = speaker
                            }
                            .font(.caption.bold()).buttonStyle(.borderless)
                        }
                        Text(line.text).textSelection(.enabled)
                    }
                }
            }
        }
    }
}

/// Always asks before writing to the calendar, because a misheard time is worse than none.
struct AddMeetingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var meeting: MeetingSuggestion
    let conversationID: UUID
    @State private var start = Date()
    @State private var conflicts: [String] = []
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $meeting.title)
                    DatePicker("Starts", selection: $start)
                    Stepper("\(meeting.durationMinutes) minutes", value: $meeting.durationMinutes, in: 15...480, step: 15)
                    TextField("Place", text: .init(get: { meeting.location ?? "" }, set: { meeting.location = $0 }))
                } footer: {
                    if !meeting.startHasTime { Text("No exact time was heard. Check the time before you add it.") }
                }
                if !conflicts.isEmpty {
                    Section("You already have") {
                        ForEach(conflicts, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Add to calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add", action: add) }
            }
            .task {
                if let suggested = meeting.start {
                    start = meeting.startHasTime
                        ? suggested
                        : Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: suggested) ?? suggested
                }
                do {
                    try await CalendarService.requestAccess()
                    check()
                } catch {
                    problem = error.localizedDescription
                }
            }
            .onChange(of: start) { check() }
            .onChange(of: meeting.durationMinutes) { check() }
        }
    }

    private func check() { conflicts = CalendarService.conflicts(from: start, minutes: meeting.durationMinutes) }

    private func add() {
        do {
            let people = meeting.people.isEmpty ? "" : "With \(meeting.people.joined(separator: ", ")). "
            try CalendarService.add(meeting, start: start, note: people + "Added from Recall.")
            model.setMeeting(meeting, to: .added, in: conversationID)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

func dayText(_ date: Date, hasTime: Bool) -> String {
    date.formatted(date: .complete, time: hasTime ? .shortened : .omitted)
}

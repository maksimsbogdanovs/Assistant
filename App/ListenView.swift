import RecallKit
import SwiftUI

struct ListenView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var showNote = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Group {
                if let live = model.live { LiveView(conversation: live) } else { idle }
            }
            .navigationTitle(model.live == nil ? "Recall" : "Listening")
            .navigationBarTitleDisplayMode(model.live == nil ? .large : .inline)
            .toolbar {
                if model.live == nil {
                    Button("New note", systemImage: "square.and.pencil") { showNote = true }
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showNote) { NoteView() }
            .sheet(isPresented: $model.showRewind) { RewindView() }
        }
    }

    private var idle: some View {
        ScrollView {
            VStack(spacing: 20) {
                Button {
                    Task { await model.startListening() }
                } label: {
                    VStack(spacing: 12) {
                        if case .preparing(let progress) = model.listening {
                            ProgressView(value: progress).tint(.white).frame(width: 110)
                            Text(progress > 0 && progress < 1 ? "Preparing \(Int(progress * 100))%" : "Preparing")
                                .font(.subheadline)
                        } else {
                            Image(systemName: "waveform").font(.system(size: 52, weight: .medium))
                            Text("Start listening").font(.headline)
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 210, height: 210)
                    .background(Color.accentColor.gradient, in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(model.listening != .off)
                .padding(.top, 24)

                if case .preparing = model.listening {
                    Text("The first start downloads the speech model, about 650 MB. Stay on Wi-Fi and keep Recall open.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    Text("Let people know you are taking notes.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                if let done = model.improving.values.first {
                    ProgressView(value: done) { Text("Improving the Latvian. Keep Recall open.").font(.footnote) }
                }
                upNext
            }
            .padding()
        }
    }

    @ViewBuilder private var upNext: some View {
        let mine = ReminderPlanner.openCommitments(in: model.conversations).filter { $0.owner != .them }
        if !mine.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("You promised").font(.headline)
                ForEach(mine.prefix(3)) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.text)
                        CommitmentDetail(item: item)
                    }
                }
                if mine.count > 3 { Button("See all \(mine.count)") { model.tab = .promises } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.fill.tertiary, in: .rect(cornerRadius: 16))
        }
    }
}

struct LiveView: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation
    @State private var marked = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if conversation.lines.isEmpty {
                    Text("Text appears after each sentence.").foregroundStyle(.secondary)
                }
                ForEach(conversation.lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(Conversation.clock(line.start))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(minWidth: 40, alignment: .trailing)
                        Text(line.text)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .defaultScrollAnchor(.bottom)
        .safeAreaInset(edge: .bottom) { controls }
        .sensoryFeedback(.success, trigger: marked)
    }

    private var controls: some View {
        VStack(spacing: 14) {
            HStack {
                switch model.listening {
                case .paused: Label("Paused by a call or another app", systemImage: "pause.fill")
                case .finishing: Label("Finishing", systemImage: "hourglass")
                default: Label("Listening", systemImage: "waveform").symbolEffect(.variableColor)
                }
                Spacer()
                Text(Conversation.clock(model.elapsed)).monospacedDigit()
            }
            .font(.subheadline).foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button {
                    model.showRewind = true
                } label: {
                    Label("Missed it?", systemImage: "gobackward").frame(maxWidth: .infinity)
                }
                Button {
                    model.bookmark()
                    marked += 1
                } label: {
                    Label("Important", systemImage: "bookmark").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)

            Button {
                Task { await model.stopListening() }
            } label: {
                Text(model.listening == .finishing ? "Writing it down…" : "Stop and recap").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .disabled(model.listening == .finishing)
        .padding()
        .background(.bar)
    }
}

/// "What did I miss?": the last moments as text at once, and a one-line explanation on request.
struct RewindView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var seconds: TimeInterval = 60
    @State private var explanation: String?
    @State private var isAsking = false

    private var lines: [TranscriptLine] {
        Memory.rewind(model.live?.lines ?? [], now: model.elapsed, seconds: seconds)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("How far back", selection: $seconds) {
                        Text("30 s").tag(TimeInterval(30))
                        Text("1 min").tag(TimeInterval(60))
                        Text("2 min").tag(TimeInterval(120))
                        Text("5 min").tag(TimeInterval(300))
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    if let explanation {
                        Text(explanation).font(.title3)
                    } else {
                        Button {
                            Task { await explain() }
                        } label: {
                            if isAsking { ProgressView() } else { Label("Sum it up", systemImage: "text.quote") }
                        }
                        .disabled(isAsking || lines.isEmpty)
                    }
                }
                Section("What was said") {
                    if lines.isEmpty { Text("Nothing was said in this time.").foregroundStyle(.secondary) }
                    ForEach(lines) { Text($0.text) }
                }
            }
            .navigationTitle("What did I miss?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onChange(of: seconds) { explanation = nil }
        }
        .presentationDetents([.medium, .large])
    }

    private func explain() async {
        isAsking = true
        defer { isAsking = false }
        do {
            explanation = try await Preference.assistant().catchUp(lines)
        } catch {
            explanation = error.localizedDescription
        }
    }
}

struct NoteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextField("Met Anna, runs the bakery. I promised to send photos on Friday.", text: $text, axis: .vertical)
                .lineLimit(5...).focused($focused).padding()
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle("Remember this")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            Task { await model.addNote(note) }
                            dismiss()
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .onAppear { focused = true }
        }
    }
}

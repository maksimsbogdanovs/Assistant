import AVFoundation
import Observation
import RecallKit
import RecallSpeech
import SwiftUI
import UIKit

@MainActor @Observable
final class AppModel {
    enum Listening: Equatable { case off, preparing(Double), on, paused, finishing }
    enum Tab: Hashable { case listen, memory, promises, people, ask }

    static let shared = AppModel()

    private(set) var conversations: [Conversation] = []
    private(set) var listening = Listening.off
    private(set) var liveID: UUID?
    private(set) var elapsed: TimeInterval = 0
    private(set) var recapping: Set<UUID> = []
    /// Conversations being heard again in Latvian, with the share that is done.
    private(set) var improving: [UUID: Double] = [:]
    private(set) var latvianDownload: Double?
    private(set) var hasLatvian = LatvianModel.isInstalled
    var recapErrors: [UUID: String] = [:]
    var alert: String?
    var tab = Tab.listen
    var showRewind = false

    private let files: ConversationFiles
    private let engine = SpeechEngine()
    private var recorder: Recorder?
    private var pump: Task<Void, Never>?
    private var stopRequested = false
    /// One at a time: each needs the graphics chip and 1.5 GB of memory.
    private var improveQueue: [UUID] = []

    init(files: ConversationFiles = ConversationFiles()) {
        self.files = files
        Recorder.deleteLeftoverAudio()
        #if DEBUG
        if DemoData.isEnabled {
            conversations = DemoData.conversations
            return
        }
        #endif
        conversations = files.load()
        recoverUnfinished()
        deleteOldTranscripts()
        Notifications.reschedule(for: conversations)
    }

    var live: Conversation? { liveID.flatMap(conversation) }
    var people: [PersonCard] { Memory.people(in: conversations) }

    func conversation(_ id: UUID) -> Conversation? { conversations.first { $0.id == id } }

    // MARK: Storage

    func update(_ id: UUID, _ change: (inout Conversation) -> Void) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        change(&conversations[index])
        persist(conversations[index])
    }

    private func persist(_ conversation: Conversation) {
        do {
            try files.save(conversation)
        } catch {
            alert = "Could not save the conversation: \(error.localizedDescription)"
        }
        if conversation.status == .done { Notifications.reschedule(for: conversations) }
    }

    func delete(_ id: UUID) {
        conversations.removeAll { $0.id == id }
        improving[id] = nil
        files.delete(id)
        Notifications.reschedule(for: conversations)
    }

    func deleteEverything() {
        for conversation in conversations where conversation.id != liveID { files.delete(conversation.id) }
        conversations.removeAll { $0.id != liveID }
        improving = [:]
        Notifications.reschedule(for: conversations)
    }

    func importBackup(_ data: Data) throws {
        let backup = try JSONDecoder().decode([Conversation].self, from: data)
        let known = Set(conversations.map(\.id))
        for conversation in backup where !known.contains(conversation.id) {
            try files.save(conversation)
            conversations.append(conversation)
        }
        conversations.sort { $0.startedAt > $1.startedAt }
        recoverUnfinished()
        Notifications.reschedule(for: conversations)
    }

    /// The app was closed while listening: keep what was heard and drop empty sessions.
    private func recoverUnfinished() {
        for conversation in conversations where conversation.status == .listening && conversation.id != liveID {
            if conversation.lines.isEmpty {
                conversations.removeAll { $0.id == conversation.id }
                files.delete(conversation.id)
            } else {
                update(conversation.id) {
                    $0.status = .needsRecap
                    $0.endedAt = $0.startedAt.addingTimeInterval($0.lines.last?.end ?? 0)
                }
            }
        }
    }

    /// Optional setting: old transcripts go, their recaps stay.
    private func deleteOldTranscripts() {
        let days = UserDefaults.standard.integer(forKey: Preference.keepDays)
        guard days > 0 else { return }
        let limit = Date().addingTimeInterval(-Double(days) * 86_400)
        for conversation in conversations
        where conversation.kind == .recorded && conversation.status == .done && conversation.startedAt < limit
            && !conversation.lines.isEmpty
        {
            update(conversation.id) { $0.lines = [] }
        }
    }

    // MARK: Listening

    func startListening() async {
        guard listening == .off else { return }
        listening = .preparing(0)
        stopRequested = false
        guard await AVAudioApplication.requestRecordPermission() else {
            listening = .off
            alert = "Recall needs the microphone. Allow it in the iPhone Settings app, under Apps, Recall."
            return
        }
        do {
            try await engine.prepare { fraction in
                Task { @MainActor in
                    if case .preparing = AppModel.shared.listening { AppModel.shared.listening = .preparing(fraction) }
                }
            }
        } catch {
            listening = .off
            alert = "The speech model could not be loaded. The first start needs internet and about 1 GB of free "
                + "space. (\(error.localizedDescription))"
            return
        }
        guard !stopRequested else {
            listening = .off
            return
        }
        await engine.beginSession()

        let conversation = Conversation()
        let audio = Recorder.folder.appending(path: "\(conversation.id.uuidString).caf")
        let recorder = Recorder()
        let events: AsyncStream<Recorder.Event>
        do {
            events = try recorder.start(recordingTo: audio)
        } catch {
            listening = .off
            alert = "The microphone could not be started. Another app may be using it."
            return
        }
        self.recorder = recorder
        conversations.insert(conversation, at: 0)
        liveID = conversation.id
        elapsed = 0
        persist(conversation)
        listening = .on
        pump = Task { await self.handle(events, for: conversation.id) }
    }

    private func handle(_ events: AsyncStream<Recorder.Event>, for id: UUID) async {
        var count = 0
        for await event in events {
            switch event {
            case .samples(let samples):
                count += samples.count
                elapsed = Double(count) / Double(SpeechEngine.sampleRate)
                do {
                    let lines = try await engine.add(samples)
                    if !lines.isEmpty { update(id) { $0.lines += lines } }
                } catch {
                    alert = "Transcription had a problem: \(error.localizedDescription)"
                }
            case .interrupted:
                if listening == .on { listening = .paused }
            case .resumed:
                if listening == .paused { listening = .on }
            case .stoppedBySystem:
                Notifications.tell("Listening stopped", "iOS took the microphone away. Open Recall to continue.")
                Task { await self.stopListening() }
            }
        }
    }

    func stopListening() async {
        stopRequested = true
        guard listening == .on || listening == .paused, let id = liveID else { return }
        listening = .finishing
        // If iOS runs out of patience, the text is already saved and the recap is written on the next launch.
        var background = UIBackgroundTaskIdentifier.invalid
        func endBackground() {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        background = UIApplication.shared.beginBackgroundTask(withName: "Finish recap") { endBackground() }
        defer { if background != .invalid { endBackground() } }

        recorder?.stop()
        recorder = nil
        await pump?.value
        pump = nil
        let rest = await engine.endSession()
        update(id) {
            $0.lines += rest
            $0.endedAt = Date()
            $0.status = .needsRecap
        }

        let audio = Recorder.folder.appending(path: "\(id.uuidString).caf")
        if conversation(id)?.lines.isEmpty == false, let voices = try? await engine.voices(in: audio) {
            update(id) { $0.lines = SpeakerAssignment.assign(voices, to: $0.lines) }
        }
        liveID = nil
        listening = .off

        if conversation(id)?.lines.isEmpty == true {
            delete(id)
            alert = "No speech was heard, so nothing was saved."
        } else {
            if hasLatvian { await improveLatvian(id, audio: audio) }
            await makeRecap(id)
        }
        try? FileManager.default.removeItem(at: audio)
    }

    // MARK: Latvian

    func downloadLatvian() async {
        guard latvianDownload == nil else { return }
        latvianDownload = 0
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            latvianDownload = nil
            hasLatvian = LatvianModel.isInstalled
            UIApplication.shared.isIdleTimerDisabled = false
        }
        do {
            try await LatvianModel.download { fraction in
                Task { @MainActor in
                    if AppModel.shared.latvianDownload != nil { AppModel.shared.latvianDownload = fraction }
                }
            }
        } catch {
            alert = "The Latvian model could not be downloaded. Keep Recall open on Wi-Fi, with 2 GB of free space, "
                + "and try again. (\(error.localizedDescription))"
        }
    }

    func removeLatvian() {
        LatvianModel.remove()
        hasLatvian = false
    }

    func skipImproving(_ id: UUID) { improving[id] = nil }

    /// iOS only lets apps use the graphics chip while they are open, and listening comes first.
    private func canImprove(_ id: UUID) -> Bool {
        UIApplication.shared.applicationState == .active && listening == .off && improveQueue.first == id
    }

    /// Listens to the recording once more with the Latvian model. Any line it cannot do keeps its first version.
    private func improveLatvian(_ id: UUID, audio: URL) async {
        let lines = (conversation(id)?.lines ?? []).filter { !LatvianEngine.looksEnglish($0.text) }
        guard !lines.isEmpty, let file = try? AVAudioFile(forReading: audio) else { return }
        improving[id] = 0
        improveQueue.append(id)
        defer {
            improving[id] = nil
            improveQueue.removeAll { $0 == id }
            UIApplication.shared.isIdleTimerDisabled = false
        }
        if UIApplication.shared.applicationState != .active {
            Notifications.tell("Open Recall to finish", "It listens once more to get the Latvian right, then writes the recap.")
        }
        var engine: LatvianEngine?
        var failures = 0
        var index = 0
        while index < lines.count, improving[id] != nil, failures < 3 {
            guard canImprove(id) else {
                // Give the memory back while waiting, so iOS has no reason to close the app.
                engine = nil
                UIApplication.shared.isIdleTimerDisabled = false
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            UIApplication.shared.isIdleTimerDisabled = true
            if engine == nil { engine = try? await LatvianEngine(model: LatvianModel.file) }
            let line = lines[index]
            guard let samples = try? LatvianEngine.samples(from: file, start: line.start, end: line.end),
                let heard = await engine?.transcribe(samples)
            else {
                // Usually the app was closed mid-sentence. Start over with a fresh engine and the same line.
                engine = nil
                if canImprove(id) { failures += 1 }
                continue
            }
            update(id) { conversation in
                guard let position = conversation.lines.firstIndex(where: { $0.id == line.id }) else { return }
                conversation.lines[position].improve(with: heard)
            }
            index += 1
            if improving[id] != nil { improving[id] = Double(index) / Double(lines.count) }
        }
    }

    func bookmark() {
        guard let liveID else { return }
        let moment = elapsed
        update(liveID) { $0.bookmarks.append(moment) }
    }

    // MARK: Recaps

    func makeRecap(_ id: UUID) async {
        guard let conversation = conversation(id), !conversation.lines.isEmpty, !recapping.contains(id), improving[id] == nil
        else { return }
        recapping.insert(id)
        recapErrors[id] = nil
        defer { recapping.remove(id) }
        do {
            let recap = try await Preference.assistant().recap(conversation, knownPeople: people.map(\.name))
            update(id) {
                // Read again: something may have been ticked off while the recap was being written.
                $0.recap = recap.carryingOverHandledItems(from: $0.recap)
                $0.status = .done
            }
        } catch {
            recapErrors[id] = error.localizedDescription
        }
    }

    func finishPendingRecaps() async {
        guard !Keychain.read().isEmpty else { return }
        for conversation in conversations where conversation.status == .needsRecap && conversation.id != liveID {
            await makeRecap(conversation.id)
        }
    }

    func addNote(_ text: String) async {
        let note = Conversation(
            kind: .note, endedAt: Date(), status: .needsRecap, lines: [TranscriptLine(start: 0, end: 0, text: text)])
        conversations.insert(note, at: 0)
        persist(note)
        await makeRecap(note.id)
    }

    func toggle(_ commitment: Commitment, in id: UUID) {
        update(id) { conversation in
            guard let index = conversation.recap?.commitments.firstIndex(where: { $0.id == commitment.id }) else { return }
            conversation.recap?.commitments[index].isDone.toggle()
        }
    }

    func setMeeting(_ meeting: MeetingSuggestion, to state: MeetingSuggestion.State, in id: UUID) {
        update(id) { conversation in
            guard let index = conversation.recap?.meetings.firstIndex(where: { $0.id == meeting.id }) else { return }
            conversation.recap?.meetings[index].state = state
        }
    }
}

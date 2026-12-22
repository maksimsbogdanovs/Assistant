import FluidAudio
import Foundation
import RecallKit

/// Speech to text on the phone. Audio never leaves this process.
public actor SpeechEngine {
    public static let sampleRate = 16_000

    private var recognizer: AsrManager?
    private var voiceDetector: VadManager?
    private var voiceState = VadStreamState.initial()
    private var cutter = UtteranceCutter()
    private var pending: [Float] = []

    public init() {}

    public var isReady: Bool { recognizer != nil && voiceDetector != nil }

    /// Loads the models. The first call downloads about 650 MB.
    public func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        if recognizer == nil {
            let models = try await AsrModels.downloadAndLoad(
                version: .ultra, progressHandler: { progress($0.fractionCompleted * 0.95) })
            let manager = AsrManager()
            try await manager.loadModels(models)
            recognizer = manager
        }
        if voiceDetector == nil { voiceDetector = try await VadManager() }
        // Fetch the speaker models up front, so the first recap does not wait for a download.
        // Without them the app still works; it just cannot tell voices apart.
        let key = "speakerModelsReady"
        if !UserDefaults.standard.bool(forKey: key), (try? await OfflineDiarizerManager().prepareModels()) != nil {
            UserDefaults.standard.set(true, forKey: key)
        }
        progress(1)
    }

    public func beginSession() {
        voiceState = .initial()
        cutter = UtteranceCutter()
        pending = []
    }

    /// Feeds microphone audio in and returns any sentences that were completed by it.
    public func add(_ samples: [Float]) async throws -> [TranscriptLine] {
        guard let voiceDetector else { return [] }
        pending += samples
        var lines: [TranscriptLine] = []
        while pending.count >= VadManager.chunkSize {
            let chunk = Array(pending.prefix(VadManager.chunkSize))
            pending.removeFirst(VadManager.chunkSize)
            let result = try await voiceDetector.processStreamingChunk(chunk, state: voiceState)
            voiceState = result.state
            var event = UtteranceCutter.VoiceEvent.none
            if let found = result.event {
                event = found.isStart ? .started(at: found.sampleIndex) : .ended(at: found.sampleIndex)
            }
            for utterance in cutter.add(chunk, event: event) {
                if let line = await transcribe(utterance) { lines.append(line) }
            }
        }
        return lines
    }

    public func endSession() async -> [TranscriptLine] {
        var utterances = cutter.add(pending, event: .none)
        pending = []
        if let last = cutter.finish() { utterances.append(last) }
        var lines: [TranscriptLine] = []
        for utterance in utterances {
            if let line = await transcribe(utterance) { lines.append(line) }
        }
        return lines
    }

    private func transcribe(_ utterance: UtteranceCutter.Utterance) async -> TranscriptLine? {
        guard let recognizer else { return nil }
        var samples = utterance.samples
        // The model rejects very short clips, so pad "yes" and "nē" with silence.
        if samples.count < Self.sampleRate { samples += Array(repeating: 0, count: Self.sampleRate - samples.count) }
        var state = TdtDecoderState.make()
        // The hint only blocks other alphabets; English words still come through.
        let text: String
        do {
            let result = try await recognizer.transcribe(samples, decoderState: &state, language: .latvian)
            text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            // Leave a visible gap instead of quietly losing what was said.
            text = "[could not be transcribed]"
        }
        guard !text.isEmpty else { return nil }
        let rate = Double(Self.sampleRate)
        return TranscriptLine(
            start: Double(utterance.startSample) / rate, end: Double(utterance.endSample) / rate, text: text)
    }

    /// Works out who spoke when, from the finished recording.
    public nonisolated func voices(in recording: URL) async throws -> [VoiceSpan] {
        let diarizer = OfflineDiarizerManager()
        try await diarizer.prepareModels()
        let result = try await diarizer.process(recording)
        return result.segments.map {
            VoiceSpan(
                label: $0.speakerId, start: TimeInterval($0.startTimeSeconds), end: TimeInterval($0.endTimeSeconds))
        }
    }
}

import AVFoundation
import Foundation
import NaturalLanguage
import RecallKit
import whisper

/// A slower second listen for Latvian, after the session: Whisper large-v3 trained on Latvian by AiLab.lv (Apache 2.0).
/// Not an actor, because each call blocks for seconds and must stay off Swift's shared threads.
public final class LatvianEngine: @unchecked Sendable {
    public enum Failure: Error { case modelUnusable, damagedDownload }

    private let queue = DispatchQueue(label: "latvian", qos: .userInitiated)
    private let context: OpaquePointer

    /// Takes about 1.5 GB of memory until it is released.
    public init(model: URL, useGPU: Bool = true) async throws {
        let load = DispatchQueue(label: "latvian.load", qos: .userInitiated)
        let pointer: OpaquePointer? = await withCheckedContinuation { done in
            load.async {
                var options = whisper_context_default_params()
                options.use_gpu = useGPU
                nonisolated(unsafe) let loaded = whisper_init_from_file_with_params(model.path, options)
                done.resume(returning: loaded)
            }
        }
        guard let pointer else { throw Failure.modelUnusable }
        context = pointer
    }

    deinit { whisper_free(context) }

    /// Nil when the model could not run, for example because iOS took the GPU away in the background.
    public func transcribe(_ samples: [Float], shortWindow: Bool = false) async -> String? {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: self.run(samples, shortWindow: shortWindow)) }
        }
    }

    private func run(_ samples: [Float], shortWindow: Bool) -> String? {
        var options = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        options.n_threads = Int32(max(2, min(6, ProcessInfo.processInfo.activeProcessorCount - 1)))
        options.no_context = true
        options.no_timestamps = true
        options.single_segment = true
        options.suppress_nst = true
        options.print_progress = false
        options.print_timestamps = false
        let padded = samples + Array(repeating: 0, count: SpeechEngine.sampleRate / 2)
        // Whisper always looks at 30 s. Looking at less is faster; 50 steps are one second.
        if shortWindow { options.audio_ctx = Int32(min(1_500, padded.count * 50 / SpeechEngine.sampleRate + 64)) }
        let status = "lv".withCString { language in
            options.language = language
            return padded.withUnsafeBufferPointer { whisper_full(context, options, $0.baseAddress, Int32($0.count)) }
        }
        guard status == 0 else { return nil }
        return (0..<whisper_full_n_segments(context))
            .compactMap { whisper_full_get_segment_text(context, $0).map { String(cString: $0) } }
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The live model writes good English, so its English lines are kept. Everything else is heard again as Latvian.
    public static func looksEnglish(_ text: String) -> Bool {
        if text == TranscriptLine.unreadable { return false }
        if text.lowercased().contains(where: { "āčēģīķļņšūž".contains($0) }) { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 1)[.english, default: 0] > 0.7
    }

    /// Reads one stretch of a 16 kHz mono recording.
    public static func samples(from file: AVAudioFile, start: TimeInterval, end: TimeInterval) throws -> [Float] {
        let rate = file.processingFormat.sampleRate
        let first = min(max(0, AVAudioFramePosition(start * rate)), file.length)
        let count = AVAudioFrameCount(max(0, min(AVAudioFramePosition(end * rate), file.length) - first))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
            return []
        }
        file.framePosition = first
        try file.read(into: buffer, frameCount: count)
        guard let channel = buffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
    }
}

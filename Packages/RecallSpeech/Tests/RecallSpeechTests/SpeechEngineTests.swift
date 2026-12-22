import AVFoundation
import RecallKit
import Testing

@testable import RecallSpeech

private let audioPath = ProcessInfo.processInfo.environment["SPEECH_AUDIO"]

/// Downloads the real models, so it only runs when SPEECH_AUDIO points at a 16 kHz mono file with two voices.
@Test(.enabled(if: audioPath != nil), .timeLimit(.minutes(20)))
func transcribesAndSeparatesVoices() async throws {
    let url = URL(fileURLWithPath: try #require(audioPath))
    let file = try AVAudioFile(forReading: url)
    let buffer = try #require(
        AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))

    let engine = SpeechEngine()
    try await engine.prepare { _ in }
    await engine.beginSession()
    let begin = Date()
    var lines: [TranscriptLine] = []
    // Same buffer size the microphone delivers.
    for start in stride(from: 0, to: samples.count, by: 1_365) {
        lines += try await engine.add(Array(samples[start..<min(start + 1_365, samples.count)]))
    }
    lines += await engine.endSession()
    print("TIME \(Date().timeIntervalSince(begin)) s for \(Double(samples.count) / 16_000) s of audio")

    lines = SpeakerAssignment.assign(try await engine.voices(in: url), to: lines)
    for line in lines { print("LINE \(line.start)-\(line.end) \(line.speaker ?? "-"): \(line.text)") }

    let text = lines.map(\.text).joined(separator: " ").lowercased()
    #expect(text.contains("contract") && text.contains("friday") && text.contains("monday"))
    #expect(zip(lines, lines.dropFirst()).allSatisfy { $0.end <= $1.start })
    #expect(Set(lines.compactMap(\.speaker)).count == 2)
}

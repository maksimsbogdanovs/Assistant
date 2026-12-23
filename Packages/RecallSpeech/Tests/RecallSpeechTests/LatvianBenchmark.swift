import AVFoundation
import RecallKit
import Testing

@testable import RecallSpeech

private let settings = ProcessInfo.processInfo.environment

/// Compares speech models on real recordings. CLIPS is a file of "language<TAB>wav<TAB>correct text" lines.
@Test(.enabled(if: settings["CLIPS"] != nil), .timeLimit(.minutes(60)))
func latvianBenchmark() async throws {
    let mode = settings["MODE"] ?? "live"
    let clips = try String(contentsOfFile: try #require(settings["CLIPS"]), encoding: .utf8)
        .split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }

    let live = SpeechEngine()
    var latvian: LatvianEngine?
    if mode == "live" {
        try await live.prepare { _ in }
    } else {
        latvian = try await LatvianEngine(
            model: URL(fileURLWithPath: try #require(settings["MODEL"])), useGPU: mode.contains("gpu"))
    }
    var errors: [String: Int] = [:]
    var words: [String: Int] = [:]
    var audio = 0.0
    var spent = 0.0
    for clip in clips {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: clip[1]))
        let samples = try LatvianEngine.samples(from: file, start: 0, end: 60)
        let begin = Date()
        var heard = ""
        if let latvian {
            heard = await latvian.transcribe(samples) ?? "FAILED"
        } else {
            await live.beginSession()
            var lines = try await live.add(samples)
            lines += await live.endSession()
            heard = lines.map(\.text).joined(separator: " ")
        }
        spent += Date().timeIntervalSince(begin)
        audio += Double(samples.count) / 16_000
        let correct = normalize(clip[2])
        let distance = editDistance(correct, normalize(heard))
        errors[clip[0], default: 0] += distance
        words[clip[0], default: 0] += correct.count
        print("CLIP \(mode) \(clip[0]) \(distance)/\(correct.count) english=\(LatvianEngine.looksEnglish(heard)) \(String(format: "%.2f", LatvianEngine.englishShare(heard))) \(heard)")
    }
    for name in words.keys.sorted() {
        print("SCORE \(mode) \(name) \(100 * errors[name]! / max(1, words[name]!))% of \(words[name]!) words wrong")
    }
    print("SPEED \(mode) \(Int(spent)) s for \(Int(audio)) s of audio")
}

private func normalize(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
}

private func editDistance(_ a: [String], _ b: [String]) -> Int {
    var row = Array(0...b.count)
    for (i, x) in a.enumerated() {
        var diagonal = row[0]
        row[0] = i + 1
        for (j, y) in b.enumerated() {
            let next = min(row[j] + 1, row[j + 1] + 1, diagonal + (x == y ? 0 : 1))
            diagonal = row[j + 1]
            row[j + 1] = next
        }
    }
    return row[b.count]
}

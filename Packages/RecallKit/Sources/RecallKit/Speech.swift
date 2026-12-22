import Foundation

/// Turns a stream of audio into utterances short enough for the speech model (15 s window).
public struct UtteranceCutter: Sendable {
    public enum VoiceEvent: Sendable, Equatable { case none, started(at: Int), ended(at: Int) }
    public struct Utterance: Sendable, Equatable {
        public var samples: [Float]
        public var startSample: Int
        public var endSample: Int { startSample + samples.count }
    }

    private var buffer: [Float] = []
    private var bufferStart = 0
    private var speechStart: Int?
    private let maxSamples: Int
    private let searchSamples: Int
    private let idleSamples: Int

    public init(sampleRate: Int = 16_000, maxSeconds: Double = 14, searchSeconds: Double = 3, idleSeconds: Double = 1) {
        maxSamples = Int(Double(sampleRate) * maxSeconds)
        searchSamples = Int(Double(sampleRate) * searchSeconds)
        idleSamples = Int(Double(sampleRate) * idleSeconds)
    }

    public var totalSamples: Int { bufferStart + buffer.count }

    /// Sample positions in `event` are absolute, counted from the first sample ever added.
    public mutating func add(_ samples: [Float], event: VoiceEvent) -> [Utterance] {
        buffer += samples
        var output: [Utterance] = []
        switch event {
        case .none: break
        case .started(let position):
            if speechStart == nil { speechStart = max(position, bufferStart) }
        case .ended(let position):
            if let utterance = cut(at: position) { output.append(utterance) }
            speechStart = nil
        }
        // Long monologue: split at the quietest moment near the limit instead of mid-word.
        while let start = speechStart, totalSamples - start >= maxSamples {
            guard let utterance = cut(at: quietestPosition(from: start + maxSamples - searchSamples, to: start + maxSamples))
            else { break }
            output.append(utterance)
            speechStart = utterance.endSample
        }
        if speechStart == nil, buffer.count > idleSamples { drop(before: totalSamples - idleSamples) }
        return output
    }

    /// Whatever is still being said when listening stops.
    public mutating func finish() -> Utterance? {
        defer { speechStart = nil }
        return cut(at: totalSamples)
    }

    private mutating func cut(at position: Int) -> Utterance? {
        guard let start = speechStart else { return nil }
        let end = min(position, totalSamples)
        guard end > start else { return nil }
        let utterance = Utterance(
            samples: Array(buffer[(start - bufferStart)..<(end - bufferStart)]), startSample: start)
        drop(before: end)
        return utterance
    }

    private mutating func drop(before position: Int) {
        let count = min(max(0, position - bufferStart), buffer.count)
        buffer.removeFirst(count)
        bufferStart += count
    }

    private func quietestPosition(from: Int, to: Int) -> Int {
        let window = 1_600
        var best = (position: to, energy: Float.greatestFiniteMagnitude)
        var position = from
        while position + window <= to {
            let offset = position - bufferStart
            let energy = buffer[offset..<(offset + window)].reduce(Float(0)) { $0 + $1 * $1 }
            if energy < best.energy { best = (position + window / 2, energy) }
            position += window / 2
        }
        return best.position
    }
}

public struct VoiceSpan: Sendable {
    public var label: String
    public var start: TimeInterval
    public var end: TimeInterval

    public init(label: String, start: TimeInterval, end: TimeInterval) {
        self.label = label
        self.start = start
        self.end = end
    }
}

public enum SpeakerAssignment {
    /// Labels each line with the voice that overlaps it most. Voices become S1, S2… in order of appearance.
    public static func assign(_ spans: [VoiceSpan], to lines: [TranscriptLine]) -> [TranscriptLine] {
        var names: [String: String] = [:]
        return lines.map { line in
            var overlap: [String: TimeInterval] = [:]
            for span in spans {
                let shared = min(span.end, line.end) - max(span.start, line.start)
                if shared > 0 { overlap[span.label, default: 0] += shared }
            }
            var line = line
            if let best = overlap.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key {
                let name = names[best] ?? "S\(names.count + 1)"
                names[best] = name
                line.speaker = name
            }
            return line
        }
    }
}

import AVFoundation

/// Microphone capture: 16 kHz mono samples for transcription, plus a temporary file used once to tell voices apart.
/// Not tied to the main actor because the audio callback runs on a real-time thread.
final class Recorder: @unchecked Sendable {
    enum Event: Sendable {
        case samples([Float])
        case interrupted
        case resumed
        case stoppedBySystem
    }

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var observers: [NSObjectProtocol] = []
    private var emit: (@Sendable (Event) -> Void)?
    private var continuation: AsyncStream<Event>.Continuation?
    private var isActive = false

    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    static var folder: URL { FileManager.default.temporaryDirectory.appending(path: "audio") }

    /// Removes audio left behind if the app was closed before it could finish.
    static func deleteLeftoverAudio() { try? FileManager.default.removeItem(at: folder) }

    func start(recordingTo url: URL) throws -> AsyncStream<Event> {
        try FileManager.default.createDirectory(
            at: Self.folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true)

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ]
        let newFile = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        lock.withLock { file = newFile }

        let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
        self.continuation = continuation
        emit = { continuation.yield($0) }
        do {
            try startEngine()
        } catch {
            stop()
            throw error
        }
        isActive = true
        observe()
        return stream
    }

    func stop() {
        isActive = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.withLock { file = nil }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        emit = nil
        // Ends the loop that reads the stream; stopping waits for it to drain.
        continuation?.finish()
        continuation = nil
    }

    private func startEngine() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, let converter = AVAudioConverter(from: source, to: Self.format) else {
            throw CocoaError(.featureUnsupported)
        }
        let emit = emit
        input.installTap(onBus: 0, bufferSize: 4_096, format: source) { [weak self] buffer, _ in
            guard let converted = Self.convert(buffer, with: converter), converted.frameLength > 0,
                let channel = converted.floatChannelData
            else { return }
            self?.lock.withLock { try? self?.file?.write(from: converted) }
            emit?(.samples(Array(UnsafeBufferPointer(start: channel[0], count: Int(converted.frameLength)))))
        }
        engine.prepare()
        try engine.start()
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var supplied = false
        nonisolated(unsafe) let input = buffer
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return input
        }
        return error == nil ? output : nil
    }

    // Phone calls and Siri take the microphone away; headphones being plugged in changes its format.
    private func observe() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) {
                [weak self] note in
                guard let self, isActive,
                    let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                    let type = AVAudioSession.InterruptionType(rawValue: raw)
                else { return }
                if type == .began { emit?(.interrupted) } else { restart() }
            })
        observers.append(
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) {
                [weak self] _ in
                guard let self, isActive, !engine.isRunning else { return }
                restart()
            })
    }

    private func restart() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try startEngine()
            emit?(.resumed)
        } catch {
            emit?(.stoppedBySystem)
        }
    }
}

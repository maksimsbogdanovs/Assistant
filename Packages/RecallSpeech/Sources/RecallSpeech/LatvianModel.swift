import CryptoKit
import Foundation

/// The optional Latvian model file. Having it on the phone is what switches the second listen on.
public enum LatvianModel {
    public static let megabytes = 1_080
    private static let bytes = 1_081_140_203
    private static let checksum = "cfbe8ad85fb44ee84ba577948c01c8157c41c0f53c1503184cbcf41fc169080c"
    // Pinned to one version, so the file can never change underneath the checksum.
    private static let source = URL(
        string: "https://huggingface.co/AiLab-IMCS-UL/whisper-large-v3-lv-late-cv19/resolve/94d86513ea085c962af2bd689dd7d1122496e16d/ggml-model-q5_0.bin")!

    public static var file: URL { URL.applicationSupportDirectory.appending(path: "Models/latvian-q5.bin") }
    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: file.path) }
    public static func remove() { try? FileManager.default.removeItem(at: file) }

    public static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appending(path: "latvian.part")
        try? FileManager.default.removeItem(at: part)
        let transfer = Transfer(destination: part, progress: progress)
        try await transfer.run(source)
        guard try await digest(of: part) == checksum else {
            try? FileManager.default.removeItem(at: part)
            throw LatvianEngine.Failure.damagedDownload
        }
        remove()
        try FileManager.default.moveItem(at: part, to: file)
        // It can be downloaded again, so it does not belong in the iCloud backup.
        var target = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    private static func digest(of url: URL) async throws -> String {
        try await Task.detached {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 1 << 22) }), !chunk.isEmpty {
                hash.update(data: chunk)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    private final class Transfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let destination: URL
        private let progress: @Sendable (Double) -> Void
        private var waiting: CheckedContinuation<Void, Error>?
        private var problem: Error?

        init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
            self.destination = destination
            self.progress = progress
        }

        func run(_ url: URL) async throws {
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            try await withCheckedThrowingContinuation { waiting in
                self.waiting = waiting
                session.downloadTask(with: url).resume()
            }
        }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
            totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
        ) {
            progress(min(1, Double(totalBytesWritten) / Double(LatvianModel.bytes)))
        }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
        ) {
            do {
                guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                try FileManager.default.moveItem(at: location, to: destination)
            } catch {
                problem = error
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error = error ?? problem { waiting?.resume(throwing: error) } else { waiting?.resume() }
            waiting = nil
        }
    }
}

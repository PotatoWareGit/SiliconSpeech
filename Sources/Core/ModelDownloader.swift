import CryptoKit
import Foundation

enum DownloadError: LocalizedError, Equatable {
    case notFound(String)
    case notASpeechModel(String)
    case http(Int)
    case damaged(String)
    case unsafePath(String)
    case noSpace(needed: Int64)

    var errorDescription: String? {
        switch self {
        case let .notFound(repository): "“\(repository)” wasn't found on Hugging Face, or it's private."
        case let .notASpeechModel(repository): "“\(repository)” has no MLX weights."
        case let .http(status): "Hugging Face answered with error \(status). Try again in a moment."
        case let .damaged(file): "“\(file)” arrived damaged. Try the download again."
        case let .unsafePath(path): "The repository contains an invalid file path: “\(path)”."
        case let .noSpace(needed):
            "There isn't enough free space. The model needs \(needed.formatted(.byteCount(style: .file)))."
        }
    }
}

/// Downloads a model repository, checks every file, and only then puts it in place. Files that
/// finished before an interruption are kept and not downloaded again.
struct ModelDownloader: Sendable {
    struct RemoteFile: Equatable, Sendable {
        let path: String
        let size: Int64
        let sha256: String?
    }

    private struct Listing: Decodable {
        struct File: Decodable {
            struct LFS: Decodable { let sha256: String? }
            let rfilename: String
            let size: Int64?
            let lfs: LFS?
        }
        let sha: String
        let siblings: [File]
    }

    let repository: String
    let destination: URL

    private var partial: URL { destination.appendingPathExtension("partial") }

    func run(progress: @escaping @Sendable (Double) -> Void) async throws {
        let (revision, files) = try await listing()
        let total = files.reduce(0) { $0 + $1.size }
        let manager = FileManager.default
        try manager.createDirectory(at: partial, withIntermediateDirectories: true)
        let existing = files.filter { Self.size(of: partial.appending(path: $0.path)) == $0.size }.reduce(0) { $0 + $1.size }
        if let free = try? partial.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, free > 0, free < total - existing {
            throw DownloadError.noSpace(needed: total - existing)
        }

        var finished: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            let target = partial.appending(path: file.path)
            if Self.size(of: target) != file.size {
                let before = finished
                let url = URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/")!.appending(path: file.path)
                let resumeFile = target.appendingPathExtension("resume")
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                let temporary = try await FileDownload(resumeFile: resumeFile).run(url) { bytes in
                    progress(Double(before + bytes) / Double(max(total, 1)))
                }
                defer { try? manager.removeItem(at: temporary) }
                try Self.verify(temporary, against: file)
                try? manager.removeItem(at: target)
                try manager.moveItem(at: temporary, to: target)
            }
            finished += file.size
            progress(Double(finished) / Double(max(total, 1)))
        }
        try? manager.removeItem(at: destination)
        try manager.moveItem(at: partial, to: destination)
    }

    private func listing() async throws -> (revision: String, files: [RemoteFile]) {
        let url = URL(string: "https://huggingface.co/api/models/\(repository)?blobs=true")!
        let (data, response) = try await URLSession.shared.data(from: url)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 401, 403, 404: throw DownloadError.notFound(repository)
        case let status: throw DownloadError.http(status)
        }
        let listing = try JSONDecoder().decode(Listing.self, from: data)
        let files = try Self.needed(listing.siblings.map {
            RemoteFile(path: $0.rfilename, size: $0.size ?? 0, sha256: $0.lfs?.sha256)
        })
        guard files.contains(where: { $0.path == "config.json" }),
              files.contains(where: { $0.path.hasSuffix(".safetensors") && !$0.path.contains("/") }) else {
            throw DownloadError.notASpeechModel(repository)
        }
        return (listing.sha, files)
    }

    /// The weights, configuration and tokenizer, without documentation or other formats.
    static func needed(_ files: [RemoteFile]) throws -> [RemoteFile] {
        let extensions: Set = ["safetensors", "json", "txt", "model", "tiktoken", "jinja"]
        return try files.filter { file in
            guard !file.path.hasPrefix("/"), !file.path.contains("\\"),
                  !file.path.split(separator: "/").contains("..") else { throw DownloadError.unsafePath(file.path) }
            return extensions.contains((file.path as NSString).pathExtension.lowercased())
                && !file.path.contains(".fp32")
        }
    }

    private static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    private static func verify(_ url: URL, against file: RemoteFile) throws {
        guard size(of: url) == file.size else { throw DownloadError.damaged(file.path) }
        guard let expected = file.sha256 else { return }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 8 << 20) }), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == expected else {
            throw DownloadError.damaged(file.path)
        }
    }
}

/// One file. The async `URLSession` methods don't report progress, so this uses a delegate.
/// An interrupted download leaves its resume data in `resumeFile` and goes on from there.
private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let resumeFile: URL
    private let lock = NSLock()
    // Guarded by `lock`.
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var isCancelled = false
    /// Failures in a row without any data in between.
    private var failures = 0
    private var isResumed = false
    // Set once, before the first task starts.
    private var url: URL!
    private var onProgress: (@Sendable (Int64) -> Void)!

    private static let maximumFailures = 8

    init(resumeFile: URL) { self.resumeFile = resumeFile }

    func run(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        self.url = url
        onProgress = progress
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = true
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { self.continuation = continuation }
                start(in: session)
            }
        } onCancel: {
            let task = lock.withLock {
                isCancelled = true
                return self.task
            }
            guard let task else { return finish(.failure(CancellationError())) }
            task.cancel { [self] data in
                try? data?.write(to: resumeFile)
                finish(.failure(CancellationError()))
            }
        }
    }

    private func start(in session: URLSession) {
        let data = try? Data(contentsOf: resumeFile)
        try? FileManager.default.removeItem(at: resumeFile)
        let isStarted = lock.withLock {
            // After a cancellation the session is invalid and may not create tasks any more.
            guard !isCancelled else { return false }
            task = data.map(session.downloadTask(withResumeData:)) ?? session.downloadTask(with: url)
            isResumed = data != nil
            task?.resume()
            return true
        }
        if !isStarted { finish(.failure(CancellationError())) }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.withLock {
            defer { continuation = nil }
            return continuation
        }?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.withLock { failures = 0 }
        onProgress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ..< 300).contains(status) else {
            // The address a download continues from expires after a while. Start over then.
            if lock.withLock({ isResumed }) { return start(in: session) }
            return finish(.failure(DownloadError.http(status)))
        }
        // The system deletes `location` when this method returns.
        let kept = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        finish(Result { try FileManager.default.moveItem(at: location, to: kept); return kept })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, !lock.withLock({ isCancelled }) else { return }
        try? ((error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data)?.write(to: resumeFile)
        let failures = lock.withLock {
            self.failures += 1
            return self.failures
        }
        guard failures <= Self.maximumFailures else { return finish(.failure(error)) }
        DispatchQueue.global().asyncAfter(deadline: .now() + min(30, pow(2, Double(failures - 1)))) { [self] in
            start(in: session)
        }
    }
}

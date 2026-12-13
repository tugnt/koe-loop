import Foundation

nonisolated struct ReferenceAudioLoader {
    static let maximumDownloadSize = 20_000_000

    private let session: URLSession
    private let temporaryDirectory: URL
    private let maximumBytes: Int

    init(
        session: URLSession = .shared,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        maximumBytes: Int = Self.maximumDownloadSize
    ) {
        self.session = session
        self.temporaryDirectory = temporaryDirectory
        self.maximumBytes = maximumBytes
    }

    @concurrent
    func localFile(for source: URL) async throws -> URL {
        guard source.scheme?.lowercased() == "https", maximumBytes > 0 else {
            throw AudioError.unavailable
        }
        var request = URLRequest(url: source)
        request.timeoutInterval = 20
        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw AudioError.invalidDownload }
        guard http.statusCode == 200 else { throw AudioError.downloadHTTPStatus(http.statusCode) }
        guard http.url?.scheme?.lowercased() == "https" else { throw AudioError.unavailable }
        guard response.expectedContentLength <= Int64(maximumBytes) || response.expectedContentLength < 0 else {
            throw AudioError.invalidDownload
        }

        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        let destination = temporaryDirectory.appending(path: "KoeReference-\(UUID().uuidString).mp3")
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw AudioError.invalidDownload
        }
        let file: FileHandle
        do {
            file = try FileHandle(forWritingTo: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        var fileIsOpen = true
        var keepFile = false
        defer {
            if fileIsOpen { try? file.close() }
            if !keepFile { try? FileManager.default.removeItem(at: destination) }
        }

        var downloadedBytes = 0
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        do {
            for try await byte in bytes {
                try Task.checkCancellation()
                guard downloadedBytes < maximumBytes else { throw AudioError.invalidDownload }
                downloadedBytes += 1
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try file.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }

        guard downloadedBytes > 0 else { throw AudioError.invalidDownload }
        if !buffer.isEmpty { try file.write(contentsOf: buffer) }
        try Task.checkCancellation()
        try file.close()
        fileIsOpen = false
        keepFile = true
        return destination
    }

    static func discard(_ url: URL) {
        if url.lastPathComponent.hasPrefix("KoeReference-") {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

nonisolated enum AudioError: Error, Equatable {
    case unavailable
    case seekFailed
    case playbackTimedOut
    case microphoneDenied
    case recordingFailed
    case invalidDownload
    case downloadHTTPStatus(Int)
    case sessionInUse
}

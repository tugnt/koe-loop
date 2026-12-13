import Foundation
import Testing

@testable import Japanese_Shadowing

@MainActor
struct ReferenceAudioLoaderTests {
    @Test func streamsValidAudioToAnOwnedTemporaryFileAndDiscardsIt() async throws {
        let (loader, directory, session) = try makeLoader(maximumBytes: 32)
        defer {
            session.invalidateAndCancel()
            try? FileManager.default.removeItem(at: directory)
        }

        let file = try await loader.localFile(for: URL(string: "https://audio.invalid/valid")!)

        #expect(file.lastPathComponent.hasPrefix("KoeReference-"))
        #expect(try Data(contentsOf: file) == AudioFixtureURLProtocol.validAudio)
        ReferenceAudioLoader.discard(file)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func rejectsOversizedKnownAndUnknownLengthResponsesWithoutLeavingFiles() async throws {
        let (loader, directory, session) = try makeLoader(maximumBytes: 16)
        defer {
            session.invalidateAndCancel()
            try? FileManager.default.removeItem(at: directory)
        }

        for path in ["oversized-known", "oversized-stream"] {
            await #expect(throws: AudioError.invalidDownload) {
                try await loader.localFile(for: URL(string: "https://audio.invalid/\(path)")!)
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }

    @Test func rejectsNonSuccessAndInsecureSourceBeforeCreatingAFile() async throws {
        let (loader, directory, session) = try makeLoader(maximumBytes: 32)
        defer {
            session.invalidateAndCancel()
            try? FileManager.default.removeItem(at: directory)
        }

        await #expect(throws: AudioError.unavailable) {
            try await loader.localFile(for: URL(string: "http://audio.invalid/valid")!)
        }
        await #expect(throws: AudioError.downloadHTTPStatus(503)) {
            try await loader.localFile(for: URL(string: "https://audio.invalid/status")!)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func cancellationRemovesThePartiallyDownloadedFile() async throws {
        let (loader, directory, session) = try makeLoader(maximumBytes: 32)
        defer {
            session.invalidateAndCancel()
            try? FileManager.default.removeItem(at: directory)
        }

        let download = Task {
            try await loader.localFile(for: URL(string: "https://audio.invalid/pending")!)
        }
        await AudioDownloadProtocolEvents.shared.waitUntilStarted()
        download.cancel()
        await #expect(throws: CancellationError.self) { try await download.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    private func makeLoader(maximumBytes: Int) throws -> (ReferenceAudioLoader, URL, URLSession) {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "KoeAudioLoaderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AudioFixtureURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let loader = ReferenceAudioLoader(
            session: session, temporaryDirectory: directory,
            maximumBytes: maximumBytes)
        return (loader, directory, session)
    }
}

nonisolated private final class AudioFixtureURLProtocol: URLProtocol {
    static let validAudio = Data([0x49, 0x44, 0x33, 0x01, 0x02, 0x03])
    private static let oversizedAudio = Data(repeating: 0x2A, count: 17)

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        if url.path == "/pending" {
            respond(to: url, status: 200, body: nil, includeLength: false)
            Task { await AudioDownloadProtocolEvents.shared.signalStarted() }
            return
        }

        switch url.path {
        case "/valid":
            respond(to: url, status: 200, body: Self.validAudio)
        case "/oversized-known":
            respond(to: url, status: 200, body: Self.oversizedAudio)
        case "/oversized-stream":
            respond(to: url, status: 200, body: Self.oversizedAudio, includeLength: false)
        case "/status":
            respond(to: url, status: 503, body: Data("unavailable".utf8))
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
        }
    }

    override func stopLoading() {}

    private func respond(to url: URL, status: Int, body: Data?, includeLength: Bool = true) {
        var headers = ["Content-Type": "audio/mpeg"]
        if includeLength, let body { headers["Content-Length"] = String(body.count) }
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: headers)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let body { client?.urlProtocol(self, didLoad: body) }
        if url.path != "/pending" { client?.urlProtocolDidFinishLoading(self) }
    }
}

private actor AudioDownloadProtocolEvents {
    static let shared = AudioDownloadProtocolEvents()

    private var started = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signalStarted() {
        started = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters.removeAll()
    }

    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

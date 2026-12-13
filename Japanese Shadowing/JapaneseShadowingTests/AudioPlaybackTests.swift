import AVFoundation
import Foundation
import Testing
import os

@testable import Japanese_Shadowing

@Suite(.serialized)
@MainActor
struct AudioPlaybackTests {
    @Test(arguments: [Float(0.75), Float(1.5)])
    func recordedTakeUsesNaturalSpeedBetweenReferencePlays(rate: Float) {
        let player = AVPlayer()
        AudioController.configurePlaybackRate(on: player, referenceRate: rate)
        #expect(player.defaultRate == rate)
        AudioController.configurePlaybackRate(on: player, referenceRate: nil)
        #expect(player.defaultRate == 1)
        AudioController.configurePlaybackRate(on: player, referenceRate: rate)
        #expect(player.defaultRate == rate)
    }

    @Test func coldAndWarmPreparationValidatesPlayableAudioAndReusesOneDownload() async throws {
        let clip = try #require(PracticeTestData.part.practiceClip(for: PracticeTestData.dialogues[0]))
        let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: source) }
        try writeTestAudio(to: source)
        CacheAudioURLProtocol.state.setAudioData(try Data(contentsOf: source))

        let clock = ContinuousClock()
        var coldSamples: [Double] = []
        var warmSamples: [Double] = []

        for iteration in 0..<5 {
            let directory = FileManager.default.temporaryDirectory.appending(
                path: "AudioPreparationBenchmark-\(UUID())"
            )
            do {
                defer { try? FileManager.default.removeItem(at: directory) }
                let configuration = URLSessionConfiguration.ephemeral
                configuration.protocolClasses = [CacheAudioURLProtocol.self]
                let session = URLSession(configuration: configuration)
                defer { session.invalidateAndCancel() }
                let loader = ReferenceAudioLoader(session: session, temporaryDirectory: directory)
                let cache = ReferenceAudioCache(
                    directory: directory,
                    downloader: { source in try await loader.localFile(for: source) }
                )

                let coldController = AudioController(referenceAudioCache: cache)
                let coldStartedAt = clock.now
                try await coldController.prepare(clip)
                coldSamples.append(Self.milliseconds(coldStartedAt.duration(to: clock.now)))
                coldController.close()
                #expect(await waitForNoLeases(cache, url: clip.audioURL))
                #expect(CacheAudioURLProtocol.state.requestCount() == iteration + 1)

                let warmController = AudioController(referenceAudioCache: cache)
                let warmStartedAt = clock.now
                try await warmController.prepare(clip)
                warmSamples.append(Self.milliseconds(warmStartedAt.duration(to: clock.now)))
                warmController.close()
                #expect(CacheAudioURLProtocol.state.requestCount() == iteration + 1)
            }
        }

        let logger = Logger(subsystem: AppLogging.subsystem, category: "AudioCacheBenchmark")
        logger.notice(
            "URLProtocol-backed valid WAV prepare median cold \(Self.median(coldSamples), format: .fixed(precision: 2)) ms, warm \(Self.median(warmSamples), format: .fixed(precision: 2)) ms across 5 runs; network requests 5 cold, 0 additional warm"
        )
    }

    @Test func secondDialogueEndsAtClipBoundary() async throws {
        let clip = try #require(PracticeTestData.part.practiceClip(for: PracticeTestData.dialogues[1]))
        let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
        let cacheDirectory = FileManager.default.temporaryDirectory.appending(path: "ReferenceAudioTest-\(UUID())")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: cacheDirectory)
        }
        try writeTestAudio(to: source)
        let cache = ReferenceAudioCache(
            directory: cacheDirectory,
            downloader: { _ in
                let destination = cacheDirectory.appending(path: "KoeReference-\(UUID()).wav")
                try FileManager.default.copyItem(at: source, to: destination)
                return destination
            },
            validator: { _ in }
        )
        let controller = AudioController(referenceAudioCache: cache)
        defer { controller.close() }
        try await controller.prepare(clip)
        let events = AsyncStream.makeStream(of: Bool.self)
        controller.onEvent = { event in events.continuation.yield(event == .ended) }
        let clock = ContinuousClock()
        let start = clock.now
        try await controller.playReference()
        #expect(controller.isPlaying)

        try await requirePlaybackEnd(events)
        let expected = clip.range.upperBound - clip.range.lowerBound
        #expect(start.duration(to: clock.now) >= .seconds(expected - 0.5))
        #expect(start.duration(to: clock.now) < .seconds(expected + 2))
    }

    @Test func startupWaitsForPlaying() async throws {
        var playing = false
        let delay = Task {
            try await Task.sleep(for: .milliseconds(70))
            playing = true
        }
        defer { delay.cancel() }
        var observedWaiting = false
        try await PlaybackStartup.wait(timeout: .seconds(2)) {
            if !playing { observedWaiting = true }
            return playing
        }
        #expect(observedWaiting)
        #expect(playing)
    }

    @Test func startupTimesOutWhilePlayerIsWaiting() async {
        await #expect(throws: AudioError.playbackTimedOut) {
            try await PlaybackStartup.wait(timeout: .milliseconds(70)) { false }
        }
    }

    @Test func startupPropagatesUnderlyingPlayerError() async {
        await #expect(throws: AudioError.seekFailed) {
            try await PlaybackStartup.wait { throw AudioError.seekFailed }
        }
    }

    @Test func startupCanBeCancelledWhileWaiting() async {
        let entered = AsyncStream.makeStream(of: Void.self)
        let startup = Task {
            try await PlaybackStartup.wait {
                entered.continuation.yield(())
                return false
            }
        }
        for await _ in entered.stream { break }
        startup.cancel()
        await #expect(throws: CancellationError.self) { try await startup.value }
        entered.continuation.finish()
    }

    @Test func closingControllerReleasesLeaseAndKeepsCachedAudioForNextSession() async throws {
        let clip = try #require(PracticeTestData.part.practiceClip(for: PracticeTestData.dialogues[0]))
        let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
        let directory = FileManager.default.temporaryDirectory.appending(path: "AudioControllerCache-\(UUID())")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: directory)
        }
        try writeTestAudio(to: source)
        let downloads = AudioPlaybackDownloadCounter()
        let cache = ReferenceAudioCache(
            directory: directory,
            downloader: { _ in try await downloads.copy(source, into: directory) }
        )

        let firstController = AudioController(referenceAudioCache: cache)
        try await firstController.prepare(clip)
        let cachedURL = try #require(try await cache.cachedFileURL(for: clip.audioURL))
        firstController.close()
        #expect(await waitForNoLeases(cache, url: clip.audioURL))
        #expect(FileManager.default.fileExists(atPath: cachedURL.path))

        let nextController = AudioController(referenceAudioCache: cache)
        try await nextController.prepare(clip)
        #expect(await downloads.requestCount() == 1)
        nextController.close()
        #expect(await waitForNoLeases(cache, url: clip.audioURL))
    }

    private func requirePlaybackEnd(
        _ events: (stream: AsyncStream<Bool>, continuation: AsyncStream<Bool>.Continuation)
    ) async throws {
        let ended = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await event in events.stream { return event }
                return false
            }
            group.addTask {
                do { try await Task.sleep(for: .seconds(12)) } catch {}
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        events.continuation.finish()
        try #require(ended)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func clearingCacheDefersRemovalUntilControllerCloses(duringPlayback: Bool) async throws {
        let clip = try #require(PracticeTestData.part.practiceClip(for: PracticeTestData.dialogues[0]))
        let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
        let directory = FileManager.default.temporaryDirectory.appending(path: "AudioPlaybackClear-\(UUID())")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: directory)
        }
        try writeTestAudio(to: source)
        let cache = ReferenceAudioCache(
            directory: directory,
            downloader: { _ in
                let destination = directory.appending(path: "KoeReference-\(UUID()).wav")
                try FileManager.default.copyItem(at: source, to: destination)
                return destination
            },
            validator: { _ in }
        )
        let observedCache = ReleaseObservingCache(cache: cache)
        let controller = AudioController(referenceAudioCache: observedCache)
        try await controller.prepare(clip)
        defer { controller.close() }
        let cachedURL = try #require(try await cache.cachedFileURL(for: clip.audioURL))

        let events = AsyncStream.makeStream(of: Bool.self)
        if duringPlayback {
            controller.onEvent = { event in events.continuation.yield(event == .ended) }
            try await controller.playReference()
            try #require(controller.isPlaying)
        }
        try await cache.clear()
        #expect(FileManager.default.fileExists(atPath: cachedURL.path))
        if duringPlayback {
            try await requirePlaybackEnd(events)
            #expect(FileManager.default.fileExists(atPath: cachedURL.path))
        }

        controller.close()
        var releases = observedCache.releases.makeAsyncIterator()
        #expect(await releases.next()?.url == cachedURL)
        #expect(!FileManager.default.fileExists(atPath: cachedURL.path))
    }

    private func waitForNoLeases(_ cache: ReferenceAudioCache, url: URL) async -> Bool {
        for _ in 0..<10_000 {
            if await cache.leaseCount(for: url) == 0 { return true }
            await Task.yield()
        }
        return false
    }

    private func writeTestAudio(to url: URL) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 40_000))
        let samples = try #require(buffer.floatChannelData?[0])
        buffer.frameLength = buffer.frameCapacity
        for index in 0..<Int(buffer.frameLength) {
            samples[index] = 0.02 * sin(2 * .pi * 220 * Float(index) / 8_000)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

}

private actor AudioPlaybackDownloadCounter {
    private var count = 0

    func copy(_ source: URL, into directory: URL) throws -> URL {
        count += 1
        let destination = directory.appending(path: "KoeReference-\(UUID()).wav")
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    func requestCount() -> Int { count }
}

nonisolated private final class CacheAudioURLProtocol: URLProtocol {
    static let state = CacheAudioURLProtocolState()

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let payload = Self.state.nextResponse()
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "audio/wav", "Content-Length": String(payload.count)])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

nonisolated private final class CacheAudioURLProtocolState: Sendable {
    private let audioData = OSAllocatedUnfairLock(initialState: Data())
    private let requests = OSAllocatedUnfairLock(initialState: 0)

    func setAudioData(_ data: Data) {
        audioData.withLock { $0 = data }
        requests.withLock { $0 = 0 }
    }

    func nextResponse() -> Data {
        requests.withLock { $0 += 1 }
        return audioData.withLock { $0 }
    }

    func requestCount() -> Int { requests.withLock { $0 } }
}

private struct ReleaseObservingCache: ReferenceAudioCaching {
    let cache: ReferenceAudioCache
    let releases: AsyncStream<ReferenceAudioLease>
    private let continuation: AsyncStream<ReferenceAudioLease>.Continuation

    init(cache: ReferenceAudioCache) {
        self.cache = cache
        (releases, continuation) = AsyncStream.makeStream()
    }

    func acquire(for source: URL) async throws -> ReferenceAudioLease {
        try await cache.acquire(for: source)
    }

    func release(_ lease: ReferenceAudioLease) async {
        await cache.release(lease)
        continuation.yield(lease)
        continuation.finish()
    }

    func invalidate(_ lease: ReferenceAudioLease) async {
        await cache.invalidate(lease)
    }
}

import Foundation
import Testing

@testable import Japanese_Shadowing

@MainActor
struct ReferenceAudioCacheTests {
    private let audioURL = URL(string: "https://audio.example.test/track.mp3?version=1&token=keep")!
    private let payload = Data("valid audio fixture".utf8)

    @Test func firstRequestDownloadsAndNextRequestReusesValidatedFile() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let validation = AudioFileValidationStub(expected: payload)
        let cache = makeCache(
            directory: directory,
            downloads: downloads,
            validator: { url in try await validation.validate(url) }
        )

        let first = try await cache.acquire(for: audioURL)
        let second = try await cache.acquire(for: audioURL)

        #expect(first.url == second.url)
        #expect(await downloads.requestCount() == 1)
        #expect(await validation.validationCount() == 1)
        #expect(try Data(contentsOf: first.url) == payload)
        await cache.release(first)
        await cache.release(second)
    }

    @Test func differentDialoguesSharingTrackReuseSameCacheEntry() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)
        let clips = try PracticeTestData.dialogues.map { dialogue in
            try #require(PracticeTestData.part.practiceClip(for: dialogue))
        }

        let first = try await cache.acquire(for: clips[0].audioURL)
        await cache.release(first)
        let second = try await cache.acquire(for: clips[1].audioURL)

        #expect(clips[0].audioURL == clips[1].audioURL)
        #expect(first.resourceKey == second.resourceKey)
        #expect(first.url == second.url)
        #expect(await downloads.requestCount() == 1)
        await cache.release(second)
    }

    @Test func cacheSurvivesCacheActorRecreation() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstDownloads = AudioFileDownloadStub(payload: payload)
        let firstCache = makeCache(directory: directory, downloads: firstDownloads)
        let first = try await firstCache.acquire(for: audioURL)
        let cachedURL = first.url
        await firstCache.release(first)

        let offlineDownloads = AudioFileDownloadStub(payload: payload)
        await offlineDownloads.setOffline(true)
        let reopenedCache = makeCache(directory: directory, downloads: offlineDownloads)
        let reopened = try await reopenedCache.acquire(for: audioURL)

        #expect(reopened.url == cachedURL)
        #expect(try Data(contentsOf: reopened.url) == payload)
        #expect(await offlineDownloads.requestCount() == 0)
        await reopenedCache.release(reopened)
    }

    @Test func startupReconciliationRemovesStaleDownloadStagingFiles() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let staleFile = directory.appending(path: "KoeReference-interrupted-download.mp3")
        try payload.write(to: staleFile)
        let cache = makeCache(directory: directory)

        #expect(try await cache.cacheSize() == 0)
        #expect(!FileManager.default.fileExists(atPath: staleFile.path))
    }

    @Test func cacheHitWorksWhenNetworkIsUnavailable() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)
        let first = try await cache.acquire(for: audioURL)
        await cache.release(first)
        await downloads.setOffline(true)

        let cached = try await cache.acquire(for: audioURL)

        #expect(cached.url == first.url)
        #expect(await downloads.requestCount() == 1)
        await cache.release(cached)
    }

    @Test func concurrentSameResourceRequestsShareOneDownload() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = SuspendedAudioDownloader(payload: payload)
        let cache = makeCache(directory: directory) { source in
            try await downloader.download(source: source, directory: directory)
        }
        let first = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await downloader.requestCount() == 1 })
        let second = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await cache.waiterCount(for: audioURL) == 2 })

        await downloader.completeAll()
        let firstLease = try await first.value
        let secondLease = try await second.value

        #expect(firstLease.url == secondLease.url)
        #expect(await downloader.requestCount() == 1)
        await cache.release(firstLease)
        await cache.release(secondLease)
    }

    @Test func cancellingOneConsumerLeavesSharedDownloadForOtherConsumer() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = SuspendedAudioDownloader(payload: payload)
        let cache = makeCache(directory: directory) { source in
            try await downloader.download(source: source, directory: directory)
        }
        let cancelledConsumer = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await downloader.requestCount() == 1 })
        let remainingConsumer = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await cache.waiterCount(for: audioURL) == 2 })

        cancelledConsumer.cancel()
        #expect(await waitUntil { await cache.waiterCount(for: audioURL) == 1 })
        // The cancelled consumer must finish even while the shared downloader remains suspended.
        await #expect(throws: CancellationError.self) { try await cancelledConsumer.value }
        #expect(await downloader.cancellationCount() == 0)
        await downloader.completeAll()

        let lease = try await remainingConsumer.value
        #expect(await downloader.requestCount() == 1)
        await cache.release(lease)
    }

    @Test func cancellingAllConsumersAllowsNewFlightAndIgnoresStaleCompletion() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = DelayedCancellationAudioDownloader(payload: payload)
        let cache = makeCache(directory: directory) { source in
            try await downloader.download(source: source, directory: directory)
        }
        let firstConsumer = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await downloader.requestCount() == 1 })
        let secondConsumer = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await cache.waiterCount(for: audioURL) == 2 })

        try await cache.clear()
        firstConsumer.cancel()
        await #expect(throws: CancellationError.self) { try await firstConsumer.value }
        #expect(await cache.waiterCount(for: audioURL) == 1)

        secondConsumer.cancel()
        await #expect(throws: CancellationError.self) { try await secondConsumer.value }
        #expect(await waitUntil { await cache.waiterCount(for: audioURL) == 0 })

        let replacementConsumer = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await downloader.requestCount() == 2 })

        await downloader.complete(request: 0)
        #expect(await waitUntil { !(await downloader.stagingFileExists(for: 0)) })
        #expect(try await cache.cachedFileURL(for: audioURL) == nil)

        await downloader.complete(request: 1)
        let replacement = try await replacementConsumer.value
        #expect(await downloader.requestCount() == 2)
        #expect(try Data(contentsOf: replacement.url) == payload)
        await cache.release(replacement)
        #expect(try await cache.cachedFileURL(for: audioURL) == replacement.url)
        #expect(FileManager.default.fileExists(atPath: replacement.url.path))
    }

    @Test func clearingDuringDownloadDefersRemovalUntilItsLeaseReleases() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = SuspendedAudioDownloader(payload: payload)
        let cache = makeCache(directory: directory) { source in
            try await downloader.download(source: source, directory: directory)
        }
        let consumer = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await downloader.requestCount() == 1 })

        try await cache.clear()
        await downloader.completeAll()
        let lease = try await consumer.value
        #expect(FileManager.default.fileExists(atPath: lease.url.path))
        #expect(try await cache.cacheSize() == Int64(payload.count))

        await cache.release(lease)
        #expect(await waitUntil { (try? await cache.cacheSize()) == 0 })
        #expect(!FileManager.default.fileExists(atPath: lease.url.path))
    }

    @Test func differentResourcesCanDownloadIndependently() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = SuspendedAudioDownloader(payload: payload)
        let cache = makeCache(directory: directory) { source in
            try await downloader.download(source: source, directory: directory)
        }
        let secondURL = URL(string: "https://audio.example.test/other.mp3")!
        let firstTask = Task { try await cache.acquire(for: audioURL) }
        let secondTask = Task { try await cache.acquire(for: secondURL) }

        #expect(await waitUntil { await downloader.requestCount() == 2 })
        await downloader.completeAll()
        let first = try await firstTask.value
        let second = try await secondTask.value

        #expect(first.url != second.url)
        #expect(await downloader.requestCount() == 2)
        await cache.release(first)
        await cache.release(second)
    }

    @Test func failedDownloadDoesNotPublishAndCanBeRetried() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        await downloads.failNextRequest()
        let cache = makeCache(directory: directory, downloads: downloads)

        await #expect(throws: AudioFileDownloadStub.Failure.self) {
            try await cache.acquire(for: audioURL)
        }
        #expect(try await cache.cachedFileURL(for: audioURL) == nil)

        let retry = try await cache.acquire(for: audioURL)
        #expect(await downloads.requestCount() == 2)
        #expect(try Data(contentsOf: retry.url) == payload)
        await cache.release(retry)
    }

    @Test func corruptedCacheEntryIsRemovedAndDownloadedAgain() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)
        let initial = try await cache.acquire(for: audioURL)
        let cachedURL = initial.url
        await cache.release(initial)
        try Data("corrupt".utf8).write(to: cachedURL)
        #expect(try await cache.cacheSize() == Int64("corrupt".utf8.count))

        let recovered = try await cache.acquire(for: audioURL)

        #expect(recovered.url == cachedURL)
        #expect(try Data(contentsOf: recovered.url) == payload)
        #expect(await downloads.requestCount() == 2)
        await cache.release(recovered)
    }

    @Test func missingCacheFileIsDownloadedAgain() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)
        let initial = try await cache.acquire(for: audioURL)
        let cachedURL = initial.url
        await cache.release(initial)
        try FileManager.default.removeItem(at: cachedURL)

        let recovered = try await cache.acquire(for: audioURL)

        #expect(await downloads.requestCount() == 2)
        #expect(FileManager.default.fileExists(atPath: recovered.url.path))
        await cache.release(recovered)
    }

    @Test func aReplacementFileAtTheSamePathDoesNotInheritAnActiveLease() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)
        let initial = try await cache.acquire(for: audioURL)

        let replacement = directory.appending(path: "replacement")
        try Data(repeating: 0x41, count: payload.count).write(to: replacement)
        try FileManager.default.removeItem(at: initial.url)
        try FileManager.default.moveItem(at: replacement, to: initial.url)

        await #expect(throws: AudioError.unavailable) { try await cache.acquire(for: audioURL) }
        #expect(await downloads.requestCount() == 1)
        await cache.release(initial)
        let recovered = try await cache.acquire(for: audioURL)
        #expect(recovered.entryID != initial.entryID)
        #expect(await downloads.requestCount() == 2)
        await cache.release(recovered)
    }

    @Test func missingLeasedFileDoesNotAllowPathReuseUntilRelease() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)
        let initial = try await cache.acquire(for: audioURL)
        try FileManager.default.removeItem(at: initial.url)
        #expect(try await cache.cacheSize() == 0)

        await #expect(throws: AudioError.unavailable) { try await cache.acquire(for: audioURL) }
        #expect(await downloads.requestCount() == 1)
        await cache.release(initial)
        let recovered = try await cache.acquire(for: audioURL)
        #expect(recovered.url == initial.url)
        #expect(recovered.entryID != initial.entryID)
        await cache.invalidate(initial)
        await cache.release(initial)
        #expect(FileManager.default.fileExists(atPath: recovered.url.path))
        #expect(await downloads.requestCount() == 2)
        await cache.release(recovered)
    }

    @Test func cacheSizeTracksExternallyRemovedZeroByteAndResizedFiles() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)

        let first = try await cache.acquire(for: audioURL)
        await cache.release(first)
        #expect(try await cache.cacheSize() == Int64(payload.count))

        try FileManager.default.removeItem(at: first.url)
        #expect(try await cache.cacheSize() == 0)
        let second = try await cache.acquire(for: audioURL)
        await cache.release(second)

        try Data().write(to: second.url)
        #expect(try await cache.cacheSize() == 0)
        #expect(!FileManager.default.fileExists(atPath: second.url.path))
        let third = try await cache.acquire(for: audioURL)
        await cache.release(third)

        let resizedPayload = Data(repeating: 0x41, count: payload.count + 7)
        try resizedPayload.write(to: third.url)
        #expect(try await cache.cacheSize() == Int64(resizedPayload.count))
        #expect(await downloads.requestCount() == 3)
    }

    @Test func oversizedDownloadIsRejectedAndStagingFileIsRemoved() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let oversized = Data(repeating: 0x41, count: ReferenceAudioLoader.maximumDownloadSize + 1)
        let downloads = AudioFileDownloadStub(payload: oversized)
        let cache = makeCache(directory: directory, downloads: downloads, validator: { _ in })

        await #expect(throws: AudioError.invalidDownload) { try await cache.acquire(for: audioURL) }
        #expect(try await cache.cachedFileURL(for: audioURL) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func completedFileIsPublishedOnlyAfterValidation() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = SuspendedAudioDownloader(payload: payload)
        let cache = makeCache(directory: directory) { source in
            try await downloader.download(source: source, directory: directory)
        }
        let task = Task { try await cache.acquire(for: audioURL) }
        #expect(await waitUntil { await downloader.requestCount() == 1 })

        let stagingFiles = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(stagingFiles.count == 1)
        #expect(stagingFiles[0].hasPrefix("KoeReference-"))
        #expect(try await cache.cachedFileURL(for: audioURL) == nil)

        await downloader.completeAll()
        let lease = try await task.value
        #expect(lease.url.lastPathComponent == "\(lease.resourceKey).mp3")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 1)
        await cache.release(lease)
    }

    @Test func cacheSizeAccountingAndLruEvictionUseAccessTime() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads, budget: Int64(payload.count))
        let secondURL = URL(string: "https://audio.example.test/second.mp3")!

        let first = try await cache.acquire(for: audioURL)
        await cache.release(first)
        let accessedAgain = try await cache.acquire(for: audioURL)
        await cache.release(accessedAgain)
        #expect(try await cache.cacheSize() == Int64(payload.count))

        let second = try await cache.acquire(for: secondURL)
        #expect(try await cache.cacheSize() == Int64(payload.count))
        #expect(try await cache.cachedFileURL(for: audioURL) == nil)
        #expect(try await cache.cachedFileURL(for: secondURL) == second.url)
        await cache.release(second)
    }

    @Test func activeLeaseProtectsFileFromEviction() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads, budget: Int64(payload.count))
        let secondURL = URL(string: "https://audio.example.test/second.mp3")!
        let active = try await cache.acquire(for: audioURL)
        let second = try await cache.acquire(for: secondURL)

        #expect(FileManager.default.fileExists(atPath: active.url.path))
        #expect(FileManager.default.fileExists(atPath: second.url.path))
        #expect(try await cache.cacheSize() == Int64(payload.count * 2))

        await cache.release(active)
        #expect(try await cache.cachedFileURL(for: audioURL) == nil)
        #expect(try await cache.cachedFileURL(for: secondURL) == second.url)
        await cache.release(second)
    }

    @Test func clearAllowsActiveEntryReuseThenDeletesItAfterFinalLeaseReleases() async throws {
        let directory = try makeDirectory()
        let takeURL = FileManager.default.temporaryDirectory.appending(path: "KoeTake-cache-test.m4a")
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: takeURL)
        }
        try Data("recording".utf8).write(to: takeURL)
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)
        let lease = try await cache.acquire(for: audioURL)

        try await cache.clear()
        #expect(FileManager.default.fileExists(atPath: lease.url.path))
        #expect(try await cache.cacheSize() == Int64(payload.count))
        #expect(FileManager.default.fileExists(atPath: takeURL.path))

        let reacquired = try await cache.acquire(for: audioURL)
        #expect(reacquired.url == lease.url)
        #expect(await downloads.requestCount() == 1)

        await cache.release(lease)
        #expect(FileManager.default.fileExists(atPath: reacquired.url.path))
        await cache.release(reacquired)
        #expect(await waitUntil { (try? await cache.cacheSize()) == 0 })
        #expect(!FileManager.default.fileExists(atPath: reacquired.url.path))
        #expect(FileManager.default.fileExists(atPath: takeURL.path))
    }

    @Test func invalidatedEntryCannotBeReacquiredUntilItsFinalLeaseReleases() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = AudioFileDownloadStub(payload: payload)
        let cache = makeCache(directory: directory, downloads: downloads)
        let first = try await cache.acquire(for: audioURL)
        let second = try await cache.acquire(for: audioURL)
        await cache.invalidate(first)

        await #expect(throws: AudioError.unavailable) { try await cache.acquire(for: audioURL) }
        #expect(FileManager.default.fileExists(atPath: first.url.path))
        #expect(try await cache.cacheSize() == Int64(payload.count))

        await cache.release(first)
        #expect(FileManager.default.fileExists(atPath: second.url.path))
        await cache.release(second)
        #expect(await waitUntil { (try? await cache.cacheSize()) == 0 })

        let replacement = try await cache.acquire(for: audioURL)
        #expect(await downloads.requestCount() == 2)
        await cache.release(replacement)
    }

    @Test func fullUrlIncludingQueryParametersDefinesCacheIdentity() {
        let first = URL(string: "https://audio.example.test/track.mp3?token=a")!
        let second = URL(string: "https://audio.example.test/track.mp3?token=b")!
        #expect(ReferenceAudioCache.resourceKey(for: first) != ReferenceAudioCache.resourceKey(for: second))
        #expect(ReferenceAudioCache.resourceKey(for: first) == ReferenceAudioCache.resourceKey(for: first))
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ReferenceAudioCacheTest-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeCache(
        directory: URL,
        downloads: AudioFileDownloadStub? = nil,
        validator: ReferenceAudioCache.Validator? = nil,
        budget: Int64 = ReferenceAudioCache.defaultBudget,
        now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 1_000) }
    ) -> ReferenceAudioCache {
        let downloadStub = downloads ?? AudioFileDownloadStub(payload: payload)
        let validationStub = AudioFileValidationStub(expected: payload)
        return ReferenceAudioCache(
            directory: directory,
            budget: budget,
            downloader: { _ in try await downloadStub.download(to: directory) },
            validator: validator ?? { try await validationStub.validate($0) },
            now: now
        )
    }

    private func makeCache(
        directory: URL,
        downloader: @escaping ReferenceAudioCache.Downloader,
        budget: Int64 = ReferenceAudioCache.defaultBudget
    ) -> ReferenceAudioCache {
        ReferenceAudioCache(
            directory: directory,
            budget: budget,
            downloader: downloader,
            validator: { _ in },
            now: { Date(timeIntervalSince1970: 1_000) }
        )
    }

    private func waitUntil(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<10_000 {
            if await condition() { return true }
            await Task.yield()
        }
        return false
    }

}

private actor AudioFileDownloadStub {
    enum Failure: Error { case offline }

    private let payload: Data
    private var requests = 0
    private var offline = false
    private var shouldFailNext = false

    init(payload: Data) { self.payload = payload }

    func download(to directory: URL) throws -> URL {
        requests += 1
        if shouldFailNext {
            shouldFailNext = false
            throw Failure.offline
        }
        guard !offline else { throw Failure.offline }
        let url = directory.appending(path: "KoeReference-\(UUID().uuidString).mp3")
        try payload.write(to: url)
        return url
    }

    func requestCount() -> Int { requests }
    func setOffline(_ value: Bool) { offline = value }
    func failNextRequest() { shouldFailNext = true }
}

private actor AudioFileValidationStub {
    private let expected: Data
    private var validations = 0

    init(expected: Data) { self.expected = expected }

    func validate(_ url: URL) throws {
        validations += 1
        guard try Data(contentsOf: url) == expected else { throw AudioError.invalidDownload }
    }

    func validationCount() -> Int { validations }
}

private actor SuspendedAudioDownloader {
    private struct PendingRequest {
        let stagingURL: URL
        let continuation: CheckedContinuation<URL, Error>
    }

    private let payload: Data
    private var requests = 0
    private var cancellations = 0
    private var pending: [UUID: PendingRequest] = [:]
    private var cancelledBeforeContinuation: Set<UUID> = []

    init(payload: Data) { self.payload = payload }

    func download(source: URL, directory: URL) async throws -> URL {
        requests += 1
        let requestID = UUID()
        let stagingURL = directory.appending(path: "KoeReference-\(UUID().uuidString).mp3")
        try payload.write(to: stagingURL)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if cancelledBeforeContinuation.remove(requestID) != nil {
                    try? FileManager.default.removeItem(at: stagingURL)
                    continuation.resume(throwing: CancellationError())
                } else {
                    pending[requestID] = PendingRequest(stagingURL: stagingURL, continuation: continuation)
                }
            }
        } onCancel: {
            Task { await self.cancel(requestID) }
        }
    }

    func completeAll() {
        let requests = pending
        pending.removeAll()
        for request in requests.values {
            request.continuation.resume(returning: request.stagingURL)
        }
    }

    func requestCount() -> Int { requests }
    func cancellationCount() -> Int { cancellations }

    private func cancel(_ requestID: UUID) {
        cancellations += 1
        guard let request = pending.removeValue(forKey: requestID) else {
            cancelledBeforeContinuation.insert(requestID)
            return
        }
        try? FileManager.default.removeItem(at: request.stagingURL)
        request.continuation.resume(throwing: CancellationError())
    }
}

private actor DelayedCancellationAudioDownloader {
    private struct PendingRequest {
        let stagingURL: URL
        let continuation: CheckedContinuation<URL, Error>
    }

    private let payload: Data
    private var pending: [Int: PendingRequest] = [:]
    private var stagingURLs: [Int: URL] = [:]

    init(payload: Data) { self.payload = payload }

    func download(source: URL, directory: URL) async throws -> URL {
        let requestID = stagingURLs.count
        let stagingURL = directory.appending(path: "KoeReference-\(UUID().uuidString).mp3")
        try payload.write(to: stagingURL)
        stagingURLs[requestID] = stagingURL

        return try await withCheckedThrowingContinuation { continuation in
            pending[requestID] = PendingRequest(stagingURL: stagingURL, continuation: continuation)
        }
    }

    func complete(request requestID: Int) {
        guard let request = pending.removeValue(forKey: requestID) else { return }
        request.continuation.resume(returning: request.stagingURL)
    }

    func requestCount() -> Int { stagingURLs.count }

    func stagingFileExists(for requestID: Int) -> Bool {
        guard let url = stagingURLs[requestID] else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}

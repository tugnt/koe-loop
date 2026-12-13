import AVFoundation
import CryptoKit
import Foundation
import OSLog

nonisolated struct ReferenceAudioLease: Hashable, Sendable {
    let id: UUID
    let resourceKey: String
    let entryID: UUID
    let url: URL
}

nonisolated protocol ReferenceAudioCaching: Sendable {
    func acquire(for source: URL) async throws -> ReferenceAudioLease
    func release(_ lease: ReferenceAudioLease) async
    func invalidate(_ lease: ReferenceAudioLease) async
}

actor ReferenceAudioCache: ReferenceAudioCaching {
    typealias Downloader = @Sendable (URL) async throws -> URL
    typealias Validator = @Sendable (URL) async throws -> Void

    private struct Entry: Sendable {
        // Entry identity scopes leases and deferred deletion to one published file generation.
        let id: UUID
        let key: String
        let url: URL
        let inode: UInt64
        var size: Int64
        var lastAccess: Date
    }

    private struct LeaseTarget: Sendable, Equatable {
        let key: String
        let entryID: UUID
    }

    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<ReferenceAudioLease, Error>]
    }

    static let shared = ReferenceAudioCache()
    static let defaultBudget: Int64 = 500 * 1024 * 1024

    private static let logger = Logger(
        subsystem: AppLogging.subsystem,
        category: "ReferenceAudioCache"
    )

    private let directory: URL
    private let budget: Int64
    private let downloader: Downloader
    private let validator: Validator
    private let now: @Sendable () -> Date

    private var didReconcile = false
    private var entries: [String: Entry] = [:]
    private var flights: [String: Flight] = [:]
    private var activeLeases: [UUID: LeaseTarget] = [:]
    // Removal is deferred per generation; a later entry at the same URL key must remain untouched.
    private var pendingRemoval: [String: Set<UUID>] = [:]
    private var invalidatedEntries: Set<UUID> = []
    private var latestAccess: Date?

    init(
        directory: URL? = nil,
        budget: Int64 = ReferenceAudioCache.defaultBudget,
        downloader: Downloader? = nil,
        validator: Validator? = nil,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        let cacheDirectory = directory ?? Self.defaultDirectory()
        self.directory = cacheDirectory
        self.budget = max(0, budget)
        self.now = now
        self.downloader =
            downloader ?? { source in
                try await ReferenceAudioLoader(temporaryDirectory: cacheDirectory).localFile(for: source)
            }
        self.validator = validator ?? Self.validateAudio
    }

    func acquire(for source: URL) async throws -> ReferenceAudioLease {
        try Task.checkCancellation()
        guard source.scheme?.lowercased() == "https" else { throw AudioError.unavailable }
        try reconcileIfNeeded()

        let key = Self.resourceKey(for: source)
        let waiterID = UUID()
        let flightID: UUID

        if let current = flights[key], !current.task.isCancelled {
            flightID = current.id
        } else {
            let operationID = UUID()
            let task = Task { await self.runFlight(source: source, key: key, operationID: operationID) }
            flights[key] = Flight(id: operationID, task: task, waiters: [:])
            flightID = operationID
        }

        let lease: ReferenceAudioLease = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard var flight = flights[key], flight.id == flightID else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                flight.waiters[waiterID] = continuation
                flights[key] = flight
            }
        } onCancel: {
            Task { await self.cancelWaiter(waiterID, key: key, flightID: flightID) }
        }

        do {
            try Task.checkCancellation()
            return lease
        } catch {
            release(lease)
            throw error
        }
    }

    func release(_ lease: ReferenceAudioLease) {
        let target = LeaseTarget(key: lease.resourceKey, entryID: lease.entryID)
        guard activeLeases[lease.id] == target else { return }
        activeLeases[lease.id] = nil
        cleanupPendingRemovals(for: lease.resourceKey)
        evictToBudget()
    }

    func invalidate(_ lease: ReferenceAudioLease) {
        let target = LeaseTarget(key: lease.resourceKey, entryID: lease.entryID)
        guard activeLeases[lease.id] == target else { return }
        pendingRemoval[lease.resourceKey, default: []].insert(lease.entryID)
        invalidatedEntries.insert(lease.entryID)
    }

    func cacheSize() throws -> Int64 {
        try reconcileIfNeeded()
        reconcileIndexedFiles()
        for key in Array(pendingRemoval.keys) {
            cleanupPendingRemovals(for: key)
        }
        evictToBudget()
        Self.logger.debug("Reference audio cache size: \(self.totalSize) bytes")
        return totalSize
    }

    func clear() throws {
        try reconcileIfNeeded()
        var firstFailure: Error?

        for key in Array(entries.keys) {
            guard let entry = entries[key] else { continue }
            if hasActiveLease(for: key) || flights[key] != nil {
                pendingRemoval[key, default: []].insert(entry.id)
                continue
            }

            do {
                try removeEntry(for: key, entryID: entry.id)
            } catch {
                firstFailure = firstFailure ?? error
            }
        }

        for (key, flight) in flights {
            pendingRemoval[key, default: []].insert(flight.id)
        }

        if let firstFailure { throw firstFailure }
        Self.logger.notice("Audio cache cleared; remaining bytes are protected by active leases: \(self.totalSize)")
    }

    func cachedFileURL(for source: URL) throws -> URL? {
        try reconcileIfNeeded()
        return entries[Self.resourceKey(for: source)]?.url
    }

    func waiterCount(for source: URL) -> Int {
        flights[Self.resourceKey(for: source)]?.waiters.count ?? 0
    }

    func leaseCount(for source: URL) -> Int {
        activeLeases.values.filter { $0.key == Self.resourceKey(for: source) }.count
    }

    static func resourceKey(for source: URL) -> String {
        SHA256.hash(data: Data(source.absoluteString.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func defaultDirectory() -> URL {
        let cachesDirectory =
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Caches", directoryHint: .isDirectory)
        return cachesDirectory.appending(path: "ReferenceAudio", directoryHint: .isDirectory)
    }

    private static func filename(for source: URL, key: String) -> String {
        let extensionCandidate = source.pathExtension.lowercased()
        let allowedExtension =
            extensionCandidate.range(of: "^[a-z0-9]{1,8}$", options: .regularExpression) != nil
            ? extensionCandidate
            : "audio"
        return "\(key).\(allowedExtension)"
    }

    private static func validateAudio(_ url: URL) async throws {
        do {
            let asset = AVURLAsset(url: url)
            let isPlayable = try await asset.load(.isPlayable)
            let duration = try await asset.load(.duration).seconds
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard isPlayable, duration.isFinite, duration > 0, !audioTracks.isEmpty else {
                throw AudioError.invalidDownload
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AudioError.invalidDownload
        }
    }

    private func reconcileIfNeeded() throws {
        guard !didReconcile else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles]
        )

        for file in files {
            let filename = file.lastPathComponent
            guard let key = Self.key(from: filename) else {
                removeStaleFile(file)
                continue
            }

            do {
                let values = try file.resourceValues(forKeys: resourceKeys)
                guard values.isRegularFile == true, let fileInfo = fileInfo(at: file), fileInfo.size > 0,
                    fileInfo.size <= ReferenceAudioLoader.maximumDownloadSize
                else {
                    removeStaleFile(file)
                    continue
                }

                let lastAccess = values.contentModificationDate ?? .distantPast
                entries[key] = Entry(
                    id: UUID(), key: key, url: file, inode: fileInfo.inode, size: fileInfo.size, lastAccess: lastAccess)
                latestAccess = max(latestAccess ?? lastAccess, lastAccess)
            } catch {
                removeStaleFile(file)
            }
        }

        didReconcile = true
        evictToBudget()
        Self.logger.info("Reference audio cache reconciled: \(self.totalSize) bytes")
    }

    private static func key(from filename: String) -> String? {
        let key = filename.split(separator: ".", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard key.count == 64, key.allSatisfy({ $0.isHexDigit }) else { return nil }
        return key
    }

    private func resolve(source: URL, key: String, operationID: UUID) async throws -> Entry {
        if var cached = entries[key] {
            let actual = fileInfo(at: cached.url)
            if invalidatedEntries.contains(cached.id) {
                guard !hasActiveLease(for: key) else { throw AudioError.unavailable }
                try removeEntry(for: key, entryID: cached.id)
            } else if let actual, actual.inode == cached.inode, actual.size > 0,
                actual.size <= ReferenceAudioLoader.maximumDownloadSize
            {
                cached.size = actual.size
                entries[key] = cached

                if !isInUse(key, entryID: cached.id) {
                    do {
                        try await validator(cached.url)
                        try Task.checkCancellation()
                        guard fileInfo(at: cached.url)?.inode == cached.inode else {
                            throw AudioError.invalidDownload
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        try Task.checkCancellation()
                        Self.logger.notice("Invalid cached reference audio removed; retrying download")
                        try removeEntry(for: key, entryID: cached.id)
                    }
                }

                if let valid = entries[key], valid.id == cached.id, !invalidatedEntries.contains(cached.id) {
                    guard isCurrentFlight(key: key, operationID: operationID) else { throw CancellationError() }
                    Self.logger.debug("Reference audio cache hit (\(valid.size) bytes)")
                    return valid
                }
            } else {
                if hasActiveLease(for: key) {
                    pendingRemoval[key, default: []].insert(cached.id)
                    invalidatedEntries.insert(cached.id)
                    throw AudioError.unavailable
                }
                try removeEntry(for: key, entryID: cached.id)
            }
        }

        try Task.checkCancellation()
        guard isCurrentFlight(key: key, operationID: operationID) else { throw CancellationError() }
        // The disk path is reused across generations, even if reconciliation removed its index entry.
        guard !hasActiveLease(for: key) else { throw AudioError.unavailable }
        Self.logger.info("Reference audio cache miss")
        let started = ContinuousClock.now
        let stagingURL = try await downloader(source)
        guard stagingURL.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else {
            ReferenceAudioLoader.discard(stagingURL)
            throw AudioError.invalidDownload
        }

        var stagingOwned = true
        defer {
            if stagingOwned { try? FileManager.default.removeItem(at: stagingURL) }
        }

        try Task.checkCancellation()
        guard let staged = fileInfo(at: stagingURL), staged.size > 0,
            staged.size <= ReferenceAudioLoader.maximumDownloadSize
        else {
            throw AudioError.invalidDownload
        }

        try await validator(stagingURL)
        try Task.checkCancellation()
        guard isCurrentFlight(key: key, operationID: operationID) else { throw CancellationError() }

        let destination = directory.appending(path: Self.filename(for: source, key: key))
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: stagingURL, to: destination)
        stagingOwned = false

        let timestamp = nextAccessDate()
        try? FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: destination.path)
        let entry = Entry(
            id: operationID, key: key, url: destination, inode: staged.inode, size: staged.size, lastAccess: timestamp)
        entries[key] = entry
        evictToBudget()

        let duration = started.duration(to: .now).components
        let elapsed = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        Self.logger.info(
            "Reference audio cached (\(staged.size) bytes, \(elapsed, format: .fixed(precision: 2)) s)"
        )
        return entry
    }

    private func runFlight(source: URL, key: String, operationID: UUID) async {
        let result: Result<Entry, Error>
        do {
            result = .success(try await resolve(source: source, key: key, operationID: operationID))
        } catch {
            result = .failure(error)
        }
        completeFlight(key: key, operationID: operationID, result: result)
    }

    private func completeFlight(key: String, operationID: UUID, result: Result<Entry, Error>) {
        guard let flight = flights[key], flight.id == operationID else {
            cleanupPendingRemovals(for: key)
            return
        }
        flights[key] = nil

        switch result {
        case .success(let entry):
            if entry.id != operationID {
                removePendingRemoval(key: key, entryID: operationID)
                touch(entry)
            }
            for continuation in flight.waiters.values {
                let lease = ReferenceAudioLease(
                    id: UUID(), resourceKey: key, entryID: entry.id, url: entry.url)
                activeLeases[lease.id] = LeaseTarget(key: key, entryID: entry.id)
                continuation.resume(returning: lease)
            }
        case .failure(let error):
            removePendingRemoval(key: key, entryID: operationID)
            for continuation in flight.waiters.values {
                continuation.resume(throwing: error)
            }
        }

        cleanupPendingRemovals(for: key)
        evictToBudget()
    }

    private func cancelWaiter(_ waiterID: UUID, key: String, flightID: UUID) {
        guard var flight = flights[key], flight.id == flightID,
            let continuation = flight.waiters.removeValue(forKey: waiterID)
        else { return }

        continuation.resume(throwing: CancellationError())
        if flight.waiters.isEmpty {
            // Detach the shared flight now so a new consumer can start while this task unwinds.
            flights[key] = nil
            flight.task.cancel()
        } else {
            flights[key] = flight
        }
    }

    private func removePendingRemoval(key: String, entryID: UUID) {
        invalidatedEntries.remove(entryID)
        guard var pending = pendingRemoval[key] else { return }
        pending.remove(entryID)
        pendingRemoval[key] = pending.isEmpty ? nil : pending
    }

    private func cleanupPendingRemovals(for key: String) {
        guard flights[key] == nil, !hasActiveLease(for: key), let pending = pendingRemoval[key] else { return }
        for entryID in pending {
            guard !isInUse(key, entryID: entryID) else { continue }
            if let entry = entries[key], entry.id == entryID {
                do {
                    try removeEntry(for: key, entryID: entryID)
                } catch {
                    Self.logger.error(
                        "Unable to remove pending cache entry: \(error.localizedDescription, privacy: .private)")
                }
            } else {
                removePendingRemoval(key: key, entryID: entryID)
            }
        }
    }

    private func reconcileIndexedFiles() {
        for var entry in Array(entries.values) {
            guard let actual = fileInfo(at: entry.url) else {
                entries[entry.key] = nil
                removePendingRemoval(key: entry.key, entryID: entry.id)
                continue
            }

            entry.size = actual.size
            entries[entry.key] = entry
            guard
                actual.inode != entry.inode || actual.size == 0
                    || actual.size > ReferenceAudioLoader.maximumDownloadSize
            else { continue }
            pendingRemoval[entry.key, default: []].insert(entry.id)
            invalidatedEntries.insert(entry.id)
            if !hasActiveLease(for: entry.key), flights[entry.key] == nil {
                do {
                    try removeEntry(for: entry.key, entryID: entry.id)
                } catch {
                    Self.logger.error(
                        "Unable to remove invalid cache file: \(error.localizedDescription, privacy: .private)")
                }
            }
        }
    }

    private func isCurrentFlight(key: String, operationID: UUID) -> Bool {
        flights[key]?.id == operationID && flights[key]?.task.isCancelled == false
    }

    private func touch(_ cached: Entry) {
        var entry = cached
        let accessedAt = nextAccessDate()
        do {
            try FileManager.default.setAttributes([.modificationDate: accessedAt], ofItemAtPath: entry.url.path)
            entry.lastAccess = accessedAt
            entries[entry.key] = entry
        } catch {
            Self.logger.notice("Could not update reference audio access time")
        }
    }

    private func nextAccessDate() -> Date {
        let current = now()
        let next = max(current, latestAccess?.addingTimeInterval(0.001) ?? current)
        latestAccess = next
        return next
    }

    private func fileInfo(at url: URL) -> (inode: UInt64, size: Int64)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let inode = attributes[.systemFileNumber] as? NSNumber,
            let size = attributes[.size] as? NSNumber
        else { return nil }
        return (inode.uint64Value, size.int64Value)
    }

    private var totalSize: Int64 {
        entries.values.reduce(0) { $0 + $1.size }
    }

    private func isInUse(_ key: String, entryID: UUID) -> Bool {
        activeLeases.values.contains { $0.key == key && $0.entryID == entryID }
    }

    private func hasActiveLease(for key: String) -> Bool {
        activeLeases.values.contains { $0.key == key }
    }

    private func evictToBudget() {
        while totalSize > budget {
            let candidate = entries.values
                .filter { !hasActiveLease(for: $0.key) && flights[$0.key] == nil }
                .min { $0.lastAccess < $1.lastAccess }
            guard let candidate else {
                Self.logger.notice("Audio cache is over budget while all eviction candidates are in use")
                return
            }

            do {
                try removeEntry(for: candidate.key, entryID: candidate.id)
            } catch {
                Self.logger.error("Cache eviction failed: \(error.localizedDescription, privacy: .private)")
                return
            }
            Self.logger.notice("Evicted reference audio (\(candidate.size) bytes)")
        }
    }

    private func removeEntry(for key: String, entryID: UUID) throws {
        guard let entry = entries[key], entryID == entry.id else { return }
        if FileManager.default.fileExists(atPath: entry.url.path) {
            try FileManager.default.removeItem(at: entry.url)
        }
        entries[key] = nil
        removePendingRemoval(key: key, entryID: entry.id)
    }

    private func removeStaleFile(_ url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
            Self.logger.debug("Removed stale reference audio staging file")
        } catch {
            Self.logger.error("Unable to remove stale cache file: \(error.localizedDescription, privacy: .private)")
        }
    }
}

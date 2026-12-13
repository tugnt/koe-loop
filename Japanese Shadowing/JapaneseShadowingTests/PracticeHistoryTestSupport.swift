import Foundation

@testable import Japanese_Shadowing

enum PracticeHistoryTestFailure: Error, Sendable {
    case read
    case write
}

enum ControlledHistoryRequest: Sendable {
    case load(UUID)
    case record(UUID, PracticeCompletion)
}

actor InMemoryPracticeHistoryPersistence: PracticeHistoryPersisting {
    private var completions: [PracticeCompletion]
    private var revision: UInt64 = 0
    private var failedReadsRemaining = 0
    private var failedWritesRemaining = 0
    private var attemptedRecordIDs: [UUID] = []

    init(completions: [PracticeCompletion] = []) {
        self.completions = completions.sorted { $0.completedAt > $1.completedAt }
    }

    func load() async throws -> PracticeHistorySnapshot {
        if failedReadsRemaining > 0 {
            failedReadsRemaining -= 1
            throw PracticeHistoryTestFailure.read
        }
        revision &+= 1
        return snapshot()
    }

    func record(_ completion: PracticeCompletion) async throws -> PracticeHistoryRecordOutcome {
        attemptedRecordIDs.append(completion.id)
        if failedWritesRemaining > 0 {
            failedWritesRemaining -= 1
            throw PracticeHistoryTestFailure.write
        }
        if !completions.contains(where: { $0.id == completion.id }) {
            completions.append(completion)
            completions.sort { $0.completedAt > $1.completedAt }
        }
        revision &+= 1
        return .saved(snapshot())
    }

    func failNextRead() {
        failedReadsRemaining += 1
    }

    func failNextWrite() {
        failedWritesRemaining += 1
    }

    func attemptedIDs() -> [UUID] {
        attemptedRecordIDs
    }

    private func snapshot() -> PracticeHistorySnapshot {
        PracticeHistorySnapshot(revision: revision, completions: completions)
    }
}

actor SuspendedPracticeHistoryPersistence: PracticeHistoryPersisting {
    private var revision: UInt64 = 1
    private var completions: [PracticeCompletion] = []
    private var loadContinuation: CheckedContinuation<PracticeHistorySnapshot, any Error>?
    private var loadRequests = AsyncStream<Void>.makeStream()

    func load() async throws -> PracticeHistorySnapshot {
        try await withCheckedThrowingContinuation { continuation in
            loadContinuation = continuation
            loadRequests.continuation.yield(())
        }
    }

    func record(_ completion: PracticeCompletion) async throws -> PracticeHistoryRecordOutcome {
        if !completions.contains(where: { $0.id == completion.id }) {
            completions.append(completion)
        }
        revision &+= 1
        return .saved(PracticeHistorySnapshot(revision: revision, completions: completions))
    }

    func waitUntilLoadStarts() async {
        for await _ in loadRequests.stream { return }
    }

    func resumeLoad(revision: UInt64 = 1, completions: [PracticeCompletion] = []) {
        loadContinuation?.resume(
            returning: PracticeHistorySnapshot(revision: revision, completions: completions)
        )
        loadContinuation = nil
        loadRequests.continuation.finish()
    }
}

actor ControlledPracticeHistoryPersistence: PracticeHistoryPersisting {
    private var pendingLoads: [UUID: CheckedContinuation<PracticeHistorySnapshot, any Error>] = [:]
    private var pendingRecords: [UUID: CheckedContinuation<PracticeHistoryRecordOutcome, any Error>] = [:]
    private var queuedRequests: [ControlledHistoryRequest] = []
    private var requestWaiters: [CheckedContinuation<ControlledHistoryRequest, Never>] = []

    func load() async throws -> PracticeHistorySnapshot {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pendingLoads[id] = continuation
                emit(.load(id))
            }
        } onCancel: {
            Task { await self.cancelLoad(id) }
        }
    }

    func record(_ completion: PracticeCompletion) async throws -> PracticeHistoryRecordOutcome {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pendingRecords[id] = continuation
                emit(.record(id, completion))
            }
        } onCancel: {
            Task { await self.cancelRecord(id) }
        }
    }

    func nextRequest() async -> ControlledHistoryRequest {
        if !queuedRequests.isEmpty { return queuedRequests.removeFirst() }
        return await withCheckedContinuation { requestWaiters.append($0) }
    }

    func succeedLoad(_ id: UUID, revision: UInt64 = 1, completions: [PracticeCompletion] = []) {
        pendingLoads.removeValue(forKey: id)?.resume(
            returning: PracticeHistorySnapshot(revision: revision, completions: completions)
        )
    }

    func failLoad(_ id: UUID, with error: any Error = PracticeHistoryTestFailure.read) {
        pendingLoads.removeValue(forKey: id)?.resume(throwing: error)
    }

    func succeedRecord(
        _ id: UUID,
        revision: UInt64 = 1,
        completions: [PracticeCompletion]
    ) {
        pendingRecords.removeValue(forKey: id)?.resume(
            returning: .saved(PracticeHistorySnapshot(revision: revision, completions: completions))
        )
    }

    func commitRecordButFailSnapshot(_ id: UUID, completion: PracticeCompletion, revision: UInt64) {
        pendingRecords.removeValue(forKey: id)?.resume(
            returning: .savedButSnapshotUnavailable(completion, revision: revision)
        )
    }

    func failRecord(_ id: UUID, with error: any Error = PracticeHistoryTestFailure.write) {
        pendingRecords.removeValue(forKey: id)?.resume(throwing: error)
    }

    private func cancelLoad(_ id: UUID) {
        pendingLoads.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }

    private func cancelRecord(_ id: UUID) {
        pendingRecords.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }

    private func emit(_ request: ControlledHistoryRequest) {
        if requestWaiters.isEmpty {
            queuedRequests.append(request)
        } else {
            requestWaiters.removeFirst().resume(returning: request)
        }
    }
}

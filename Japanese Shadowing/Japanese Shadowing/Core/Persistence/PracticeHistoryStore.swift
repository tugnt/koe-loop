import Foundation
import Observation
import os

nonisolated struct PracticeCompletion: Codable, Identifiable, Sendable {
    let id: UUID
    let lessonID: Int
    let lessonNo: Int
    let dialogueExternalID: String
    let completedAt: Date
    var lessonTitle: String? = nil
    var dialogueNo: Int? = nil
    var dialogueTitle: String? = nil
    /// Duration of the saved recording, not total listening or session time.
    var durationSeconds: Double? = nil
}

nonisolated enum PracticeHistoryStatus: Equatable, Sendable {
    case idle
    case loading
    case ready
    case unavailable
    case savedButSnapshotUnavailable
}

nonisolated enum PracticeHistoryError: LocalizedError, Sendable {
    case unavailable
    case malformedRecord
    case snapshotUnavailable

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "Practice history is unavailable."
        case .malformedRecord:
            "A saved practice history record is incomplete or invalid."
        case .snapshotUnavailable:
            "Practice was saved, but the history snapshot could not be refreshed."
        }
    }
}

@Observable @MainActor
final class PracticeHistoryStore {
    private(set) var completions: [PracticeCompletion] = []
    private(set) var status: PracticeHistoryStatus = .idle

    private let persistence: any PracticeHistoryPersisting
    @ObservationIgnored private var operationSequence: UInt64 = 0
    @ObservationIgnored private var latestSettledSequence: UInt64 = 0
    @ObservationIgnored private var settledStatus: PracticeHistoryStatus = .idle
    @ObservationIgnored private var activeLoadIDs: Set<UUID> = []
    @ObservationIgnored private var snapshotRevision: UInt64 = 0
    @ObservationIgnored private var committedSinceSnapshot: [UUID: (completion: PracticeCompletion, revision: UInt64)] =
        [:]
    private static let logger = Logger(
        subsystem: AppLogging.subsystem,
        category: "PracticeHistory"
    )

    init(persistence: any PracticeHistoryPersisting = CoreDataPracticeHistoryPersistence()) {
        self.persistence = persistence
    }

    func load() async {
        guard status == .idle else { return }
        await refresh()
    }

    func retryLoading() async {
        await refresh()
    }

    func record(_ completion: PracticeCompletion) async throws {
        let sequence = nextOperationSequence()
        defer { updateVisibleStatus() }

        do {
            switch try await persistence.record(completion) {
            case .saved(let snapshot):
                publish(snapshot)
                settle(.ready, sequence: sequence)
            case .savedButSnapshotUnavailable(let savedCompletion, let revision):
                publishCommittedCompletion(savedCompletion, revision: revision)
                settle(
                    .savedButSnapshotUnavailable, sequence: sequence, failure: PracticeHistoryError.snapshotUnavailable)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            settle(.unavailable, sequence: sequence, failure: error)
            throw error
        }
    }

    private func refresh() async {
        let requestID = UUID()
        let sequence = nextOperationSequence()
        activeLoadIDs.insert(requestID)
        status = .loading
        defer {
            activeLoadIDs.remove(requestID)
            updateVisibleStatus()
        }

        do {
            let snapshot = try await persistence.load()
            try Task.checkCancellation()
            publish(snapshot)
            settle(.ready, sequence: sequence)
        } catch is CancellationError {
            // Cancellation removes this request in defer and restores the last settled state.
        } catch {
            settle(.unavailable, sequence: sequence, failure: error)
        }
    }

    private func nextOperationSequence() -> UInt64 {
        operationSequence &+= 1
        return operationSequence
    }

    private func settle(_ newStatus: PracticeHistoryStatus, sequence: UInt64, failure: Error? = nil) {
        guard sequence >= latestSettledSequence else { return }
        latestSettledSequence = sequence
        settledStatus = newStatus
        if let failure {
            Self.logger.error("Practice history operation failed: \(failure.localizedDescription, privacy: .private)")
        }
    }

    private func updateVisibleStatus() {
        status = activeLoadIDs.isEmpty ? settledStatus : .loading
    }

    private func publish(_ snapshot: PracticeHistorySnapshot) {
        guard snapshot.revision >= snapshotRevision else { return }
        snapshotRevision = snapshot.revision
        let snapshotIDs = Set(snapshot.completions.map(\.id))
        committedSinceSnapshot = committedSinceSnapshot.filter { id, record in
            record.revision > snapshotRevision && !snapshotIDs.contains(id)
        }
        completions = snapshot.completions + committedSinceSnapshot.values.map(\.completion)
        if !committedSinceSnapshot.isEmpty {
            completions.sort { $0.completedAt > $1.completedAt }
        }
    }

    private func publishCommittedCompletion(_ completion: PracticeCompletion, revision: UInt64) {
        // A partial result confirms only this write. It cannot supersede earlier writes or a full snapshot.
        guard revision > snapshotRevision, !completions.contains(where: { $0.id == completion.id }) else { return }
        committedSinceSnapshot[completion.id] = (completion, revision)
        completions.append(completion)
        completions.sort { $0.completedAt > $1.completedAt }
    }
}

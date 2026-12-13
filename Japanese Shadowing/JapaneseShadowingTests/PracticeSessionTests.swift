import Foundation
import Testing

@testable import Japanese_Shadowing

@MainActor
struct PracticeSessionTests {
    @Test func recordingPreemptsSuspendedReferencePreparation() async throws {
        let audio = FakeAudio()
        let preparation = AudioStartup()
        audio.preparation = preparation
        let model = try await session(audio: audio)
        let playback = try #require(model.listen())
        await preparation.waitUntilRequested()
        #expect(model.phase == .startingPlayback)
        let capture = try #require(model.startRecording())
        await capture.value
        #expect(model.phase == .recording)
        #expect(playback.isCancelled)
        preparation.confirm()
        await playback.value
        #expect(model.phase == .recording)
        #expect(audio.actions == ["prepare", "stop", "record"])
        model.stop()
        #expect(model.phase == .reviewing)
    }

    @Test func recordingWithoutReferencePersistsTheFullTakeDuration() async throws {
        let audio = FakeAudio()
        audio.recordingDuration = 120
        let history = await makeHistory()
        let model = try await session(audio: audio, history: history, hasReference: false)
        let start = try #require(model.startRecording())
        await start.value
        #expect(audio.actions == ["stop", "record"])
        #expect(model.phase == .recording)
        model.stop()
        #expect(model.phase == .reviewing)
        #expect(model.reviewPlayback == .idle)
        await model.complete()
        #expect(history.completions.first?.durationSeconds == 120)
    }

    @Test func recordingStopsReferenceAndIgnoresLatePlaybackEvents() async throws {
        let audio = FakeAudio()
        let model = try await session(audio: audio)
        let listen = try #require(model.listen())
        await listen.value
        #expect(model.phase == .listening)
        let start = try #require(model.startRecording())
        audio.onEvent?(.ended)
        await start.value
        audio.onEvent?(.failed)
        audio.onEvent?(.ended)
        #expect(model.phase == .recording)
        #expect(audio.actions == ["prepare", "listen", "stop", "record"])
        model.stop()
        await model.retry()
        #expect(audio.discards == 1)
        #expect(model.phase == .ready)
    }

    @Test func failedDownloadLeavesRecordingAvailable() async throws {
        let audio = FakeAudio()
        audio.referenceError = .unavailable
        let model = try await session(audio: audio)
        let listen = try #require(model.listen())
        await listen.value
        #expect(model.phase == .ready)
        #expect(model.displayedErrorMessage != nil)
        let start = try #require(model.startRecording())
        await start.value
        #expect(model.phase == .recording)
        #expect(audio.actions == ["prepare", "stop", "stop", "record"])
    }

    @Test func savedAttemptCanReplayReferenceAndClosesOnExit() async throws {
        let audio = FakeAudio()
        let history = await makeHistory()
        let model = try await session(audio: audio, history: history)
        let start = try #require(model.startRecording())
        await start.value
        model.stop()
        await model.complete()

        #expect(model.phase == .completed)
        #expect(audio.discards == 1)
        #expect(audio.closures == 0)
        #expect(history.completions.count == 1)

        let replay = try #require(model.listen())
        #expect(model.phase == .startingPlayback)
        #expect(model.listen() == nil)
        await replay.value
        #expect(model.phase == .listening)
        #expect(audio.actions.suffix(2) == ["prepare", "listen"])
        await model.complete()
        #expect(history.completions.count == 1)

        model.closeAudioForNavigationIfSafe()
        model.closeAudioForNavigationIfSafe()
        #expect(audio.closures == 1)
    }

    @Test func duplicateStartAndStopFinalizeOnlyOnce() async throws {
        let audio = FakeAudio()
        let model = try await session(audio: audio)
        let start = try #require(model.startRecording())
        #expect(model.startRecording() == nil)
        await start.value
        #expect(model.phase == .recording)
        model.stop()
        audio.onEvent?(.ended)
        model.stop()
        #expect(model.phase == .reviewing)
        #expect(audio.starts == 1)
        #expect(audio.finalizations == 1)
    }

    @Test(arguments: [true, false])
    func manualStopFinalizesOnlyPlayableTakes(playable: Bool) async throws {
        let audio = FakeAudio()
        audio.playable = playable
        let guardState = PracticeNavigationGuard()
        let model = try await session(audio: audio, navigationGuard: guardState)
        let start = try #require(model.startRecording())
        await start.value

        model.stop()

        #expect(audio.finalizations == 1)
        #expect((model.displayedErrorMessage == nil) == playable)
        #expect(guardState.protectsUnfinishedTake == playable)
        if playable {
            #expect(model.phase == .reviewing)
            #expect(audio.discards == 0)
            await model.complete()
            #expect(model.phase == .completed)
        } else {
            guard case .failure = model.phase else {
                Issue.record("An invalid take must not enter review")
                return
            }
            await model.complete()
            #expect(model.phase != .completed)
        }
    }

    @Test func reviewSwitchFailureRetryAndStopKeepTheTake() async throws {
        let audio = FakeAudio()
        let model = try await session(audio: audio)
        let start = try #require(model.startRecording())
        await start.value
        model.stop()
        model.listen()
        #expect(model.reviewPlayback == .preparing(.reference))
        model.playRecording()
        #expect(model.reviewPlayback == .preparing(.recording))
        audio.onEvent?(.failed)
        #expect(model.reviewPlayback == .failed(.recording))
        #expect(model.displayedErrorMessage != nil)
        model.playRecording()
        #expect(model.displayedErrorMessage == nil)
        model.playRecording()
        #expect(model.reviewPlayback == .idle)
        audio.onEvent?(.ended)
        #expect(model.phase == .reviewing)
        #expect(audio.discards == 0)
    }

    @Test func interruptionRetainsPlayableTakeForReview() async throws {
        let audio = FakeAudio()
        let model = try await session(audio: audio)
        let start = try #require(model.startRecording())
        await start.value
        model.backgrounded()
        #expect(model.phase == .reviewing)
        #expect(model.errorMessage != nil)
        #expect(audio.finalizations == 1)
        await model.complete()
        await model.complete()
        #expect(model.phase == .completed)
        #expect(audio.discards == 1)
        #expect(audio.closures == 0)
    }

    @Test func navigationIsBlockedUntilAnUnfinishedTakeIsExplicitlyDiscarded() async throws {
        let audio = FakeAudio()
        let guardState = PracticeNavigationGuard()
        let model = try await session(audio: audio, navigationGuard: guardState)
        let start = try #require(model.startRecording())

        #expect(model.phase == .startingRecording)
        #expect(guardState.protectsUnfinishedTake)
        #expect(guardState.rejectNavigationChangeIfNeeded())
        #expect(guardState.exitRequestID == 1)

        await start.value
        model.stop()
        #expect(model.phase == .reviewing)
        #expect(guardState.protectsUnfinishedTake)

        model.closeAudioForNavigationIfSafe()
        #expect(audio.closures == 0)
        #expect(audio.discards == 0)

        model.discardTakeForExit()
        #expect(model.phase == .ready)
        #expect(!guardState.protectsUnfinishedTake)
        #expect(audio.discards == 1)
        model.closeAudioForNavigationIfSafe()
        #expect(audio.closures == 1)
        #expect(!guardState.rejectNavigationChangeIfNeeded())
    }

    @Test func deniedMicrophoneAllowsRetryWithoutStartingCapture() async throws {
        let audio = FakeAudio()
        audio.startError = .microphoneDenied
        let model = try await session(audio: audio)
        let start = try #require(model.startRecording())
        await start.value
        #expect(model.microphoneDenied)
        #expect(audio.starts == 0)
        await model.retry()
        #expect(model.phase == .ready)
    }

    @Test func audioOwnedByAnotherPracticeSessionHasActionableRecoveryCopy() async throws {
        let audio = FakeAudio()
        audio.startError = .sessionInUse
        let model = try await session(audio: audio)
        let start = try #require(model.startRecording())

        await start.value

        #expect(
            model.displayedErrorMessage == "Audio is in use by another practice session. Close it before trying again.")
    }

    @Test func waitsForCaptureBeforeShowingRecording() async throws {
        let audio = FakeAudio()
        let model = try await session(audio: audio)
        let startup = AudioStartup()
        audio.startup = startup
        let start = try #require(model.startRecording())
        await startup.waitUntilRequested()
        #expect(model.phase == .startingRecording)
        startup.confirm()
        await start.value
        #expect(model.phase == .recording)
    }

    @Test func failedRecordingStartupCannotBeCompleted() async throws {
        let history = await makeHistory()
        for error in [AudioError.unavailable, .recordingFailed] {
            let audio = FakeAudio()
            audio.startError = error
            let model = try await session(audio: audio, history: history)
            let start = try #require(model.startRecording())
            await start.value
            guard case .failure = model.phase else {
                Issue.record("Expected startup to fail")
                return
            }
            await model.complete()
            #expect(history.completions.isEmpty)
            #expect(audio.finalizations == 0)
            await model.retry()
            #expect(model.phase == .ready)
        }
    }

    @Test func ignoresLateAudioConfirmationAfterCancelOrClose() async throws {
        for close in [false, true] {
            let audio = FakeAudio()
            let model = try await session(audio: audio)
            let startup = AudioStartup()
            audio.startup = startup
            let start = try #require(model.startRecording())
            await startup.waitUntilRequested()
            if close {
                model.closeAudio()
                model.closeAudio()
                #expect(audio.closures == 1)
            } else {
                model.discardTakeForExit()
                #expect(model.phase == .ready)
            }
            startup.confirm()
            await start.value
            #expect(model.phase != .recording)
            #expect(audio.finalizations == 0)
        }
    }

    @Test func saveFailureKeepsTakeAndAllowsCompletionToBeRetried() async throws {
        let persistence = InMemoryPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        await history.load()
        await persistence.failNextWrite()
        let audio = FakeAudio()
        let model = try await session(audio: audio, history: history)
        let start = try #require(model.startRecording())
        await start.value
        model.stop()
        await model.complete()
        #expect(model.phase == .reviewing)
        #expect(model.errorMessage != nil)
        #expect(audio.closures == 0)
        #expect(history.completions.isEmpty)
        await model.complete()
        await model.complete()
        #expect(model.phase == .completed)
        #expect(history.status == .ready)
        #expect(model.errorMessage == nil)
        #expect(history.completions.count == 1)
        #expect(audio.discards == 1)
        #expect(audio.closures == 0)
        let attemptedIDs = await persistence.attemptedIDs()
        #expect(attemptedIDs.count == 2)
        #expect(attemptedIDs[0] == attemptedIDs[1])
    }

    @Test func durableSaveCannotBeDiscardedWhileCompletionIsInFlight() async throws {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let initialLoad = Task { await history.load() }
        guard case .load(let loadID) = await persistence.nextRequest() else {
            Issue.record("Expected history initialization")
            return
        }
        await persistence.succeedLoad(loadID)
        await initialLoad.value

        let audio = FakeAudio()
        let guardState = PracticeNavigationGuard()
        let model = try await session(audio: audio, history: history, navigationGuard: guardState)
        let start = try #require(model.startRecording())
        await start.value
        model.stop()

        let completionTask = Task { await model.complete() }
        guard case .record(let requestID, let attempt) = await persistence.nextRequest() else {
            Issue.record("Expected the durable completion write")
            return
        }
        #expect(model.phase == .saving)
        #expect(guardState.protectsUnfinishedTake)
        #expect(guardState.rejectNavigationChangeIfNeeded())

        await model.complete()
        model.discardTakeForExit()
        model.closeAudioForNavigationIfSafe()
        #expect(model.phase == .saving)
        #expect(audio.discards == 0)
        #expect(audio.closures == 0)

        await persistence.succeedRecord(requestID, revision: 2, completions: [attempt])
        await completionTask.value
        #expect(model.phase == .completed)
        #expect(history.completions.map(\.id) == [attempt.id])
        #expect(audio.discards == 1)
        #expect(audio.closures == 0)
        model.closeAudioForNavigationIfSafe()
        #expect(audio.closures == 1)
    }

    @Test func committedCompletionIsShownAsCompleteWhenHistoryRefreshFails() async throws {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let previousAttempt = PracticeCompletion(
            id: UUID(), lessonID: 1, lessonNo: 1, dialogueExternalID: "previous",
            completedAt: .now, durationSeconds: 8
        )
        let initialLoad = Task { await history.load() }
        guard case .load(let loadID) = await persistence.nextRequest() else {
            Issue.record("Expected history initialization")
            return
        }
        await persistence.succeedLoad(loadID, completions: [previousAttempt])
        await initialLoad.value

        let audio = FakeAudio()
        let model = try await session(audio: audio, history: history)
        let start = try #require(model.startRecording())
        await start.value
        model.stop()

        let completionTask = Task { await model.complete() }
        guard case .record(let requestID, let attempt) = await persistence.nextRequest() else {
            Issue.record("Expected the durable completion write")
            return
        }
        await persistence.commitRecordButFailSnapshot(
            requestID,
            completion: attempt,
            revision: 2
        )
        await completionTask.value

        #expect(model.phase == .completed)
        #expect(history.status == .savedButSnapshotUnavailable)
        #expect(Set(history.completions.map(\.id)) == Set([attempt.id, previousAttempt.id]))
        #expect(model.errorMessage == nil)
        #expect(audio.discards == 1)
        #expect(audio.closures == 0)
    }

    private func session(
        audio: FakeAudio, history: PracticeHistoryStore? = nil,
        navigationGuard: PracticeNavigationGuard? = nil, hasReference: Bool = true
    ) async throws -> PracticeSessionViewModel {
        let clip = try #require(PracticeTestData.part.practiceClip(for: PracticeTestData.dialogues[0]))
        let activeHistory: PracticeHistoryStore
        if let history {
            activeHistory = history
        } else {
            activeHistory = await makeHistory()
        }
        let model = PracticeSessionViewModel(
            dialogue: clip.dialogue, clip: hasReference ? clip : nil, lessonID: 1, lessonNo: 1,
            language: .english, audio: audio,
            history: activeHistory,
            onExitProtectionChange: { navigationGuard?.updateTakeProtection($0) })
        return model
    }

    private func makeHistory() async -> PracticeHistoryStore {
        let history = PracticeHistoryStore(persistence: InMemoryPracticeHistoryPersistence())
        await history.load()
        return history
    }
}

@MainActor
private final class FakeAudio: AudioControlling {
    var onEvent: ((AudioEvent) -> Void)?
    var playable = true
    var startError: AudioError?
    var referenceError: AudioError?
    var recordingDuration: TimeInterval = 0
    private(set) var actions: [String] = []
    var preparation: AudioStartup?
    var startup: AudioStartup?
    private(set) var referenceElapsed: TimeInterval = 0
    private(set) var lastRecordingDuration: TimeInterval = 0
    private(set) var starts = 0
    private(set) var finalizations = 0
    private(set) var closures = 0
    private(set) var discards = 0

    func prepare(_ clip: PracticeClip) async throws {
        actions.append("prepare")
        await preparation?.waitForConfirmation()
        if let referenceError { throw referenceError }
    }
    func playReference() async throws { actions.append("listen") }
    func seekReference(to elapsed: TimeInterval) async throws { referenceElapsed = elapsed }
    func setReferenceRate(_: Float) {}
    func startRecording() async throws {
        if let startError { throw startError }
        actions.append("record")
        starts += 1
        await startup?.waitForConfirmation()
    }
    func finishRecording() -> URL? {
        finalizations += 1
        lastRecordingDuration = recordingDuration
        return playable ? URL(filePath: "/tmp/test-take.m4a") : nil
    }
    func playRecording() async throws {}
    func pauseReference() {}
    func stopPlayback() { actions.append("stop") }
    func discardRecording() { discards += 1 }
    func close() { closures += 1 }
}

@MainActor
private final class AudioStartup {
    private let requested = AsyncStream.makeStream(of: Void.self)
    private var confirmation: CheckedContinuation<Void, Never>?

    func waitUntilRequested() async {
        for await _ in requested.stream { return }
    }

    func waitForConfirmation() async {
        await withCheckedContinuation { continuation in
            confirmation = continuation
            requested.continuation.yield(())
            requested.continuation.finish()
        }
    }

    func confirm() {
        confirmation?.resume()
        confirmation = nil
    }
}

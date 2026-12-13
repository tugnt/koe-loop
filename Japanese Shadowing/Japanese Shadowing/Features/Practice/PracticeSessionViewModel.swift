import Foundation
import Observation

@Observable @MainActor
final class PracticeSessionViewModel {
    private(set) var phase: PracticePhase = .ready {
        didSet { onExitProtectionChange(phase.protectsUnfinishedTake) }
    }
    private(set) var errorMessage: String?
    private(set) var microphoneDenied = false
    private(set) var reviewPlayback: ReviewPlayback = .idle
    private(set) var repeatsReference = false
    private let audio: any AudioControlling
    private let dialogue: Dialogue
    private let clip: PracticeClip?
    private let lessonID: Int
    private let lessonNo: Int
    private let lessonTitle: String?
    private let language: AppLanguage
    private let history: PracticeHistoryStore
    private let onExitProtectionChange: @MainActor (Bool) -> Void
    private var attemptID = UUID()
    private var operation: Task<Void, Never>?
    private var operationID = UUID()
    private var closed = false

    enum ReviewSource: Equatable { case reference, recording }

    enum ReviewPlayback: Equatable {
        case idle
        case preparing(ReviewSource)
        case playing(ReviewSource)
        case failed(ReviewSource)

        var activeSource: ReviewSource? {
            switch self {
            case .preparing(let source), .playing(let source): source
            case .idle, .failed: nil
            }
        }
    }

    init(
        dialogue: Dialogue, clip: PracticeClip?, lessonID: Int, lessonNo: Int, lessonTitle: String? = nil,
        language: AppLanguage,
        audio: any AudioControlling, history: PracticeHistoryStore,
        onExitProtectionChange: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.dialogue = dialogue
        self.clip = clip
        self.lessonID = lessonID
        self.lessonNo = lessonNo
        self.lessonTitle = lessonTitle?.isEmpty == true ? nil : lessonTitle
        self.language = language
        self.audio = audio
        self.history = history
        self.onExitProtectionChange = onExitProtectionChange
        audio.onEvent = { [weak self] event in self?.handle(event) }
    }

    var displayedErrorMessage: String? {
        if case .failure(let message) = phase { return message }
        return errorMessage
    }

    private func prepareReference() async throws {
        guard let clip else { throw AudioError.unavailable }
        try await audio.prepare(clip)
        try Task.checkCancellation()
    }

    @discardableResult
    func listen() -> Task<Void, Never>? {
        if phase == .reviewing {
            playReview(.reference)
            return nil
        }
        guard !closed, phase == .ready || phase == .completed, clip != nil else { return nil }
        errorMessage = nil
        phase = .startingPlayback
        run {
            try await self.prepareReference()
            try await self.audio.playReference()
            try Task.checkCancellation()
            self.phase = .listening
        } onFailure: { error in
            self.referenceFailed(error)
        }
        return operation
    }

    @discardableResult
    func startRecording() -> Task<Void, Never>? {
        guard !closed, phase == .ready || phase == .startingPlayback || phase == .listening else { return nil }
        invalidateOperation()
        audio.stopPlayback()
        errorMessage = nil
        microphoneDenied = false
        attemptID = UUID()
        phase = .startingRecording
        run {
            try await self.audio.startRecording()
            try Task.checkCancellation()
            self.phase = .recording
        } onFailure: { error in
            self.fail(error)
        }
        return operation
    }

    func stop() { finish(interrupted: false) }

    func discardTakeForExit() {
        guard phase.protectsUnfinishedTake, phase != .saving else { return }
        invalidateOperation()
        audio.stopPlayback()
        audio.discardRecording()
        reviewPlayback = .idle
        errorMessage = nil
        phase = .ready
    }

    func pauseListening() {
        guard phase == .listening else {
            stopListening()
            return
        }
        invalidateOperation()
        audio.pauseReference()
        phase = .ready
    }

    func seekReference(to elapsed: TimeInterval) {
        guard let clip, phase == .ready || phase == .listening else { return }
        let duration = clip.range.upperBound - clip.range.lowerBound
        let target = min(max(0, elapsed), duration)
        run {
            try await self.prepareReference()
            try await self.audio.seekReference(to: target)
        } onFailure: { error in
            self.referenceFailed(error)
        }
    }

    func skipReference(by offset: TimeInterval) {
        seekReference(to: audio.referenceElapsed + offset)
    }

    func setReferenceRate(_ rate: Float) {
        guard phase == .ready || phase == .listening else { return }
        audio.setReferenceRate(rate)
    }

    func toggleRepeat() {
        repeatsReference.toggle()
    }

    private func stopListening() {
        guard phase == .listening || phase == .startingRecording || phase == .startingPlayback else { return }
        invalidateOperation()
        audio.stopPlayback()
        if phase == .startingRecording { audio.discardRecording() }
        phase = .ready
    }

    func playRecording() { playReview(.recording) }

    private func playReview(_ source: ReviewSource) {
        guard phase == .reviewing else { return }
        let isSelected = reviewPlayback.activeSource == source
        stopReviewPlayback()
        errorMessage = nil
        guard !isSelected else { return }
        reviewPlayback = .preparing(source)
        run {
            switch source {
            case .reference:
                try await self.prepareReference()
                try await self.audio.playReference()
            case .recording: try await self.audio.playRecording()
            }
            try Task.checkCancellation()
            self.reviewPlayback = .playing(source)
        } onFailure: { error in
            self.reviewFailed(error)
        }
    }

    func retry() async {
        switch phase {
        case .reviewing:
            stopReviewPlayback()
            audio.discardRecording()
            errorMessage = nil
            phase = .ready
        case .failure:
            errorMessage = nil
            phase = .ready
        default:
            break
        }
    }

    func complete() async {
        guard phase == .reviewing else { return }
        stopReviewPlayback()
        phase = .saving
        do {
            try await history.record(
                PracticeCompletion(
                    id: attemptID,
                    lessonID: lessonID,
                    lessonNo: lessonNo,
                    dialogueExternalID: dialogue.externalID,
                    completedAt: .now,
                    lessonTitle: lessonTitle,
                    dialogueNo: dialogue.dialogueNo,
                    dialogueTitle: dialogue.titleJa,
                    durationSeconds: audio.lastRecordingDuration > 0 ? audio.lastRecordingDuration : nil
                ))
            guard phase == .saving else { return }
            errorMessage = nil
            audio.discardRecording()
            phase = .completed
        } catch is CancellationError {
            guard phase == .saving else { return }
            phase = .reviewing
        } catch {
            guard phase == .saving else { return }
            phase = .reviewing
            errorMessage = AppCopy.text("Couldn't save progress. Try completing again.", language: language)
        }
    }

    func backgrounded() {
        if phase == .ready { audio.stopPlayback() }
        handle(.interrupted)
    }

    func closeAudio() {
        guard !closed else { return }
        closed = true
        invalidateOperation()
        audio.onEvent = nil
        audio.close()
        reviewPlayback = .idle
    }

    func closeAudioForNavigationIfSafe() {
        guard !phase.protectsUnfinishedTake else { return }
        closeAudio()
    }

    private func run(
        _ action: @escaping @MainActor () async throws -> Void, onFailure: @escaping @MainActor (Error) -> Void
    ) {
        invalidateOperation()
        let id = operationID
        operation = Task {
            guard !Task.isCancelled, operationID == id else { return }
            do { try await action() } catch {
                guard !Task.isCancelled, operationID == id else { return }
                onFailure(error)
            }
        }
    }

    private func invalidateOperation() {
        operationID = UUID()
        operation?.cancel()
        operation = nil
    }

    private func stopReviewPlayback() {
        invalidateOperation()
        audio.stopPlayback()
        reviewPlayback = .idle
    }

    private func reviewFailed(_ error: Error) {
        guard let source = reviewPlayback.activeSource else { return }
        stopReviewPlayback()
        reviewPlayback = .failed(source)
        errorMessage = message(for: error)
    }

    private func handle(_ event: AudioEvent) {
        switch phase {
        case .recording:
            if event == .interrupted { finish(interrupted: true) }
        case .startingRecording:
            if event == .interrupted { stopListening() }
        case .listening, .startingPlayback:
            if event == .failed {
                referenceFailed(AudioError.unavailable)
            } else if phase == .listening && event == .ended && repeatsReference {
                phase = .ready
                listen()
            } else {
                let endedBeforeStart = phase == .startingPlayback && event == .ended
                stopListening()
                if endedBeforeStart { errorMessage = message(for: AudioError.unavailable) }
            }
        case .reviewing:
            guard let source = reviewPlayback.activeSource else { return }
            if event == .failed || (event == .ended && reviewPlayback == .preparing(source)) {
                reviewFailed(AudioError.unavailable)
            } else {
                stopReviewPlayback()
            }
        default:
            break
        }
    }

    private func finish(interrupted: Bool) {
        guard phase == .recording else { return }
        phase = .finalizing
        invalidateOperation()
        if audio.finishRecording() != nil {
            phase = .reviewing
            errorMessage = interrupted ? AppCopy.text("The recording was interrupted.", language: language) : nil
        } else {
            fail(AudioError.recordingFailed)
        }
    }

    private func referenceFailed(_ error: Error) {
        invalidateOperation()
        audio.stopPlayback()
        phase = .ready
        errorMessage = message(for: error)
    }

    private func fail(_ error: Error) {
        if case AudioError.microphoneDenied = error { microphoneDenied = true }
        phase = .failure(message(for: error))
    }

    private func message(for error: Error) -> String {
        switch error as? AudioError {
        case .microphoneDenied:
            AppCopy.text("Allow microphone access in Settings.", language: language)
        case .recordingFailed:
            AppCopy.text("Couldn't record a playable take.", language: language)
        case .sessionInUse:
            AppCopy.text(
                "Audio is in use by another practice session. Close it before trying again.",
                language: language)
        default:
            AppCopy.text("Audio is unavailable. Please try again.", language: language)
        }
    }
}

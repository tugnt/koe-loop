import AVFoundation
import OSLog

@MainActor
final class AudioSessionCoordinator {
    static let shared = AudioSessionCoordinator()

    private static let logger = Logger(subsystem: AppLogging.subsystem, category: "AudioSession")

    private let configureCategory: @MainActor (Bool) throws -> Void
    private let setActive: @MainActor (Bool) async -> Bool
    private var ownerID: UUID?
    private var recordingProfile: Bool?
    private var transitionID: UUID?
    private var transition: Task<Result<Void, Error>, Never>?

    init(
        configureCategory: @escaping @MainActor (Bool) throws -> Void = AudioSessionCoordinator.configureCategory,
        setActive: @escaping @MainActor (Bool) async -> Bool = AudioSessionCoordinator.setSessionActive
    ) {
        self.configureCategory = configureCategory
        self.setActive = setActive
    }

    func activate(ownerID: UUID, recording: Bool) async throws {
        if let currentOwner = self.ownerID {
            guard currentOwner == ownerID else { throw AudioError.sessionInUse }
            if recordingProfile == recording {
                if let transition { try await transition.value.get() }
                try Task.checkCancellation()
                guard self.ownerID == ownerID else { throw CancellationError() }
                return
            }
        } else {
            self.ownerID = ownerID
        }

        let operationID = UUID()
        transitionID = operationID
        recordingProfile = recording
        let previousTransition = transition
        let activation = Task { @MainActor [configureCategory, setActive, weak self] in
            _ = await previousTransition?.value
            guard self?.ownerID == ownerID, self?.transitionID == operationID else {
                throw CancellationError()
            }
            try configureCategory(recording)
            guard await setActive(true) else { throw AudioError.unavailable }
            guard self?.ownerID == ownerID, self?.transitionID == operationID else {
                throw CancellationError()
            }
        }
        transition = Task { @MainActor in
            do {
                try await activation.value
                return .success(())
            } catch {
                return .failure(error)
            }
        }

        do {
            try await activation.value
        } catch {
            if self.ownerID == ownerID, transitionID == operationID {
                self.ownerID = nil
                recordingProfile = nil
                transitionID = nil
                let failedTransition = transition
                let setActive = self.setActive
                transition = Task { @MainActor in
                    _ = await failedTransition?.value
                    return await setActive(false) ? .success(()) : .failure(AudioError.unavailable)
                }
            }
            throw error
        }
    }

    func deactivate(ownerID: UUID) {
        guard self.ownerID == ownerID else { return }
        self.ownerID = nil
        recordingProfile = nil
        transitionID = nil

        let previousTransition = transition
        let setActive = self.setActive
        transition = Task { @MainActor in
            _ = await previousTransition?.value
            return await setActive(false) ? .success(()) : .failure(AudioError.unavailable)
        }
    }

    private static func configureCategory(recording: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        let started = ContinuousClock.now
        do {
            if recording {
                try session.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
            } else {
                try session.setCategory(.playback, mode: .spokenAudio)
            }
        } catch {
            logFailure("set audio session category", error, since: started)
            throw error
        }
    }

    private static func setSessionActive(_ active: Bool) async -> Bool {
        let session = AVAudioSession.sharedInstance()
        let started = ContinuousClock.now
        let step = active ? "activate audio session" : "deactivate audio session"
        if #available(iOS 27.0, *) {
            let (success, error): (Bool, Error?) = await withCheckedContinuation { continuation in
                if active {
                    session.activate(options: []) { success, error in
                        continuation.resume(returning: (success, error))
                    }
                } else {
                    session.deactivate(options: .notifyOthersOnDeactivation) { success, error in
                        continuation.resume(returning: (success, error))
                    }
                }
            }
            if !success { logFailure(step, error ?? AudioError.unavailable, since: started) }
            return success
        }

        do {
            try session.setActive(active, options: active ? [] : .notifyOthersOnDeactivation)
            return true
        } catch {
            logFailure(step, error, since: started)
            return false
        }
    }

    private static func logFailure(_ step: String, _ error: Error, since started: ContinuousClock.Instant) {
        let failure = error as NSError
        let duration = started.duration(to: .now).components
        let elapsed = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        logger.error(
            "\(step, privacy: .public) failed (\(failure.domain, privacy: .public) \(failure.code)) after \(elapsed, format: .fixed(precision: 2)) s"
        )
    }
}

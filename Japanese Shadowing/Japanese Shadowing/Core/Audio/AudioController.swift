import AVFoundation
import OSLog
import Observation

enum AudioEvent: Equatable {
    case ended
    case interrupted
    case failed
}

@MainActor
protocol AudioControlling: AnyObject {
    var onEvent: ((AudioEvent) -> Void)? { get set }
    var referenceElapsed: TimeInterval { get }
    var lastRecordingDuration: TimeInterval { get }
    func prepare(_ clip: PracticeClip) async throws
    func playReference() async throws
    func seekReference(to elapsed: TimeInterval) async throws
    func setReferenceRate(_ rate: Float)
    func startRecording() async throws
    func finishRecording() -> URL?
    func playRecording() async throws
    func pauseReference()
    func stopPlayback()
    func discardRecording()
    func close()
}

@Observable @MainActor
final class AudioController: AudioControlling {
    private(set) var elapsed: TimeInterval = 0
    private(set) var referenceElapsed: TimeInterval = 0
    private(set) var referenceRate: Float = 1
    private(set) var lastRecordingDuration: TimeInterval = 0
    private(set) var isPlaying = false
    @ObservationIgnored var onEvent: ((AudioEvent) -> Void)?
    @ObservationIgnored private let session = AVAudioSession.sharedInstance()
    @ObservationIgnored private let sessionCoordinator: AudioSessionCoordinator
    @ObservationIgnored private let referenceAudioCache: any ReferenceAudioCaching
    @ObservationIgnored private let sessionOwnerID = UUID()
    @ObservationIgnored private var playbackPlayer: AVPlayer?
    private var player: AVPlayer {
        if let playbackPlayer { return playbackPlayer }
        let player = AVPlayer()
        playbackPlayer = player
        return player
    }
    @ObservationIgnored private var reference: (lease: ReferenceAudioLease, range: ClosedRange<Double>)?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var take: URL?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var observedSessionGeneration: UUID?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var playerObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var captureMonitor: Task<Void, Never>?
    @ObservationIgnored private var pausedReference = false
    @ObservationIgnored private var playingReference = false
    @ObservationIgnored private var ownsSessionLease = false
    private let logger = Logger(subsystem: AppLogging.subsystem, category: "Audio")

    init(
        referenceAudioCache: any ReferenceAudioCaching = ReferenceAudioCache.shared,
        sessionCoordinator: AudioSessionCoordinator = .shared
    ) {
        self.referenceAudioCache = referenceAudioCache
        self.sessionCoordinator = sessionCoordinator
    }

    func prepare(_ clip: PracticeClip) async throws {
        if reference != nil { return }
        let id = generation
        let started = ContinuousClock.now
        do {
            let lease = try await referenceAudioCache.acquire(for: clip.audioURL)
            do {
                let duration: Double
                do {
                    duration = try await AVURLAsset(url: lease.url).load(.duration).seconds
                } catch {
                    if !(error is CancellationError), !Task.isCancelled {
                        await referenceAudioCache.invalidate(lease)
                    }
                    throw error
                }
                try checkOperation(id)
                guard duration.isFinite, clip.range.upperBound <= duration + 0.08 else {
                    throw AudioError.unavailable
                }
                if let reference {
                    await referenceAudioCache.release(lease)
                    guard reference.lease.resourceKey == lease.resourceKey, reference.range == clip.range else {
                        throw AudioError.unavailable
                    }
                    return
                }
                reference = (lease, clip.range)
            } catch {
                await referenceAudioCache.release(lease)
                throw error
            }
        } catch {
            if !(error is CancellationError), !Task.isCancelled {
                logFailure("load reference", error, since: started)
            }
            throw error
        }
    }

    func playReference() async throws {
        if !pausedReference { try await seekReference(to: 0) }
        pausedReference = false
        playingReference = true
        try await startPlayback()
    }

    func seekReference(to elapsed: TimeInterval) async throws {
        guard let reference else { throw AudioError.unavailable }
        let duration = reference.range.upperBound - reference.range.lowerBound
        let target = min(max(0, elapsed), duration)
        let shouldResume = isPlaying && playingReference

        if playbackPlayer?.currentItem == nil {
            let item = AVPlayerItem(url: reference.lease.url)
            item.forwardPlaybackEndTime = CMTime(seconds: reference.range.upperBound, preferredTimescale: 600)
            stopPlayback()
            install(item)
            playingReference = true
        }

        let id = generation
        let position = CMTime(seconds: reference.range.lowerBound + target, preferredTimescale: 600)
        let seeked = await player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero)
        try checkOperation(id)
        guard seeked else { throw AudioError.seekFailed }

        referenceElapsed = target
        pausedReference = !shouldResume
        if shouldResume {
            player.defaultRate = referenceRate
            player.play()
            isPlaying = true
        } else {
            player.pause()
            isPlaying = false
        }
    }

    func setReferenceRate(_ rate: Float) {
        referenceRate = min(max(rate, 0.5), 2)
        playbackPlayer?.defaultRate = referenceRate
        if isPlaying && playingReference {
            playbackPlayer?.rate = referenceRate
        }
    }

    func startRecording() async throws {
        guard recorder == nil else { throw AudioError.recordingFailed }
        stopPlayback()
        let id = generation
        let granted = await AVAudioApplication.requestRecordPermission()
        try checkOperation(id)
        guard granted else { throw AudioError.microphoneDenied }

        do {
            try await activate(recording: true)
            try beginRecording()
            lastRecordingDuration = 0
            monitorCapture(for: id)
        } catch {
            if generation == id { stopPlayback() }
            throw error
        }
    }

    private func monitorCapture(for id: UUID) {
        captureMonitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self, self.generation == id, let recorder = self.recorder else { return }
                guard recorder.isRecording else {
                    self.emit(.interrupted, for: id)
                    if self.generation == id { self.stopPlayback() }
                    return
                }
                self.elapsed = recorder.currentTime
            }
        }
    }

    // AVPlayer retains defaultRate across item changes. A take must play at its recorded speed.
    static func configurePlaybackRate(on player: AVPlayer, referenceRate: Float?) {
        player.defaultRate = referenceRate ?? 1
    }

    private func startPlayback() async throws {
        let id = generation
        let started = ContinuousClock.now
        do {
            try await activate(recording: false)
            Self.configurePlaybackRate(on: player, referenceRate: playingReference ? referenceRate : nil)
            player.play()
            try await PlaybackStartup.wait(startedAt: started) {
                try self.checkOperation(id)
                if self.player.status == .failed { throw self.player.error ?? AudioError.unavailable }
                if self.player.currentItem?.status == .failed {
                    throw self.player.currentItem?.error ?? AudioError.unavailable
                }
                return self.player.currentItem?.status == .readyToPlay && self.player.timeControlStatus == .playing
            }
            isPlaying = true
        } catch {
            if !(error is CancellationError) { logFailure("start playback", error, since: started) }
            if generation == id { stopPlayback() }
            throw error
        }
    }

    private func beginRecording() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "KoeTake-\(UUID().uuidString).m4a")
        let started = ContinuousClock.now
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
            ]
            let capture = try AVAudioRecorder(url: url, settings: settings)
            guard capture.prepareToRecord(), capture.record() else { throw AudioError.recordingFailed }
            recorder = capture
            take = url
        } catch {
            try? FileManager.default.removeItem(at: url)
            logFailure("start recorder", error, since: started)
            throw AudioError.recordingFailed
        }
    }

    func finishRecording() -> URL? {
        stopPlayback()
        guard let take, let file = try? AVAudioFile(forReading: take), file.length > 0 else {
            discardRecording()
            return nil
        }
        lastRecordingDuration = Double(file.length) / file.processingFormat.sampleRate
        return take
    }

    func playRecording() async throws {
        guard let take else { throw AudioError.recordingFailed }
        stopPlayback()
        playingReference = false
        let item = AVPlayerItem(url: take)
        install(item)
        try await startPlayback()
    }

    func pauseReference() {
        player.pause()
        isPlaying = false
        pausedReference = player.currentItem != nil
    }

    func stopPlayback() {
        pausedReference = false
        playingReference = false
        generation = UUID()
        stopCapture()
        isPlaying = false
        resetPlayer()
        if ownsSessionLease {
            ownsSessionLease = false
            sessionCoordinator.deactivate(ownerID: sessionOwnerID)
        }
    }

    private func resetPlayer() {
        playerObservations.removeAll()
        playbackPlayer?.pause()
        playbackPlayer?.currentItem?.cancelPendingSeeks()
        playbackPlayer?.replaceCurrentItem(with: nil)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        observedSessionGeneration = nil
        if let timeObserver {
            playbackPlayer?.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        elapsed = 0
        referenceElapsed = 0
    }

    // Ending capture leaves the file available for review until explicitly discarded.
    private func stopCapture() {
        captureMonitor?.cancel()
        captureMonitor = nil
        recorder?.stop()
        recorder = nil
    }

    func discardRecording() {
        stopCapture()
        if let take { try? FileManager.default.removeItem(at: take) }
        take = nil
    }

    func close() {
        stopPlayback()
        discardRecording()
        let lease = reference?.lease
        reference = nil
        if let lease {
            let cache = referenceAudioCache
            Task { await cache.release(lease) }
        }
    }

    private func checkOperation(_ id: UUID) throws {
        try Task.checkCancellation()
        guard generation == id else { throw CancellationError() }
    }

    func activate(recording: Bool) async throws {
        let id = generation
        let started = ContinuousClock.now
        ownsSessionLease = true
        do {
            try await sessionCoordinator.activate(ownerID: sessionOwnerID, recording: recording)
            try checkOperation(id)
            observeSession(for: id)
        } catch {
            if generation == id, ownsSessionLease {
                ownsSessionLease = false
                sessionCoordinator.deactivate(ownerID: sessionOwnerID)
            }
            if !(error is CancellationError) {
                logFailure("acquire audio session", error, since: started)
            }
            throw error
        }
    }

    private func install(_ item: AVPlayerItem) {
        if playbackPlayer?.status == .failed { playbackPlayer = nil }
        player.replaceCurrentItem(with: item)
        let id = generation
        let started = ContinuousClock.now
        let center = NotificationCenter.default
        playerObservations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkPlayback(for: id, since: started) }
            },
            player.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkPlayback(for: id, since: started) }
            },
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkPlayback(for: id, since: started) }
            },
        ]
        observers = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) {
                [weak self] _ in
                Task { @MainActor in self?.emit(.ended, for: id) }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) {
                [weak self] notification in
                let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
                Task { @MainActor in
                    self?.playbackFailed(error ?? AudioError.unavailable as NSError, for: id, since: started)
                }
            },
        ]

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == id else { return }
                if self.playingReference, let reference = self.reference {
                    let position = self.player.currentTime().seconds - reference.range.lowerBound
                    if position.isFinite {
                        self.referenceElapsed = min(
                            max(0, position), reference.range.upperBound - reference.range.lowerBound)
                    }
                }

            }
        }
    }

    private func checkPlayback(for id: UUID, since started: ContinuousClock.Instant) {
        guard generation == id, let item = player.currentItem else { return }
        if item.status == .failed || player.status == .failed {
            playbackFailed(item.error ?? player.error ?? AudioError.unavailable, for: id, since: started)
        } else {
            isPlaying = player.timeControlStatus == .playing
        }
    }

    private func playbackFailed(_ error: Error, for id: UUID, since started: ContinuousClock.Instant) {
        guard generation == id else { return }
        logFailure("playback", error, since: started)
        stopPlayback()
        onEvent?(.failed)
    }

    private func logFailure(_ step: String, _ error: Error, since started: ContinuousClock.Instant) {
        let failure = error as NSError
        let code: Int
        if case AudioError.downloadHTTPStatus(let status) = error { code = status } else { code = failure.code }
        let duration = started.duration(to: .now).components
        let elapsed = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        logger.error(
            "\(step, privacy: .public) failed (\(failure.domain, privacy: .public) \(code)) after \(elapsed, format: .fixed(precision: 2)) s"
        )
    }

    private func observeSession(for id: UUID) {
        guard observedSessionGeneration != id else { return }
        observedSessionGeneration = id

        let center = NotificationCenter.default
        let interruptionObserver: NSObjectProtocol
        if #available(iOS 27.0, *) {
            interruptionObserver = center.addObserver(
                forName: AVAudioSession.didBecomeInactiveNotification, object: session, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.emit(.interrupted, for: id) }
            }
        } else {
            interruptionObserver = center.addObserver(
                forName: AVAudioSession.interruptionNotification, object: session, queue: .main
            ) { [weak self] notification in
                guard
                    notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                        == AVAudioSession.InterruptionType.began.rawValue
                else { return }
                Task { @MainActor in self?.emit(.interrupted, for: id) }
            }
        }

        observers += [
            interruptionObserver,
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) {
                [weak self] notification in
                guard
                    notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                        == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                else { return }
                Task { @MainActor in self?.emit(.interrupted, for: id) }
            },
        ]
    }

    private func emit(_ event: AudioEvent, for id: UUID) {
        guard generation == id else { return }
        onEvent?(event)
    }
}

@MainActor
enum PlaybackStartup {
    static func wait(
        startedAt: ContinuousClock.Instant = .now,
        timeout: Duration = .seconds(5),
        isPlaying: () throws -> Bool
    ) async throws {
        let deadline = startedAt.advanced(by: timeout)
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw AudioError.playbackTimedOut }
            if try isPlaying() { return }
            try await Task.sleep(until: min(deadline, .now.advanced(by: .milliseconds(20))), clock: .continuous)
        }
    }
}

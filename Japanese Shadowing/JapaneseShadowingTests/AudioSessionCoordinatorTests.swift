import Foundation
import Testing

@testable import Japanese_Shadowing

@MainActor
struct AudioSessionCoordinatorTests {
    @Test func changingFromListeningToRecordingUpdatesTheSessionProfile() async throws {
        let driver = SessionDriver()
        let coordinator = makeCoordinator(driver)
        let ownerID = UUID()

        try await coordinator.activate(ownerID: ownerID, recording: false)
        try await coordinator.activate(ownerID: ownerID, recording: true)

        #expect(driver.events == [.category(false), .active(true), .category(true), .active(true)])
        coordinator.deactivate(ownerID: ownerID)
    }

    @Test func repeatedActivationForTheSameOwnerAndProfileIsIdempotent() async throws {
        let driver = SessionDriver()
        let coordinator = makeCoordinator(driver)
        let ownerID = UUID()

        try await coordinator.activate(ownerID: ownerID, recording: false)
        try await coordinator.activate(ownerID: ownerID, recording: false)

        #expect(driver.events == [.category(false), .active(true)])
        coordinator.deactivate(ownerID: ownerID)
    }

    @Test func aSecondControllerCannotTakeAnActiveSessionAndTransitionsStayOrdered() async throws {
        let driver = SessionDriver()
        let coordinator = makeCoordinator(driver)
        let firstOwner = UUID()
        let secondOwner = UUID()

        try await coordinator.activate(ownerID: firstOwner, recording: false)
        await #expect(throws: AudioError.sessionInUse) {
            try await coordinator.activate(ownerID: secondOwner, recording: false)
        }
        coordinator.deactivate(ownerID: secondOwner)
        coordinator.deactivate(ownerID: firstOwner)
        try await coordinator.activate(ownerID: secondOwner, recording: false)

        #expect(
            driver.events == [
                .category(false), .active(true), .active(false), .category(false), .active(true),
            ])
        coordinator.deactivate(ownerID: secondOwner)
    }

    @Test func failedActivationCanBeRetriedWithoutKeepingAStaleOwner() async throws {
        let driver = SessionDriver(activationSucceeds: false)
        let coordinator = makeCoordinator(driver)
        let ownerID = UUID()

        await #expect(throws: AudioError.unavailable) {
            try await coordinator.activate(ownerID: ownerID, recording: false)
        }

        driver.activationSucceeds = true
        try await coordinator.activate(ownerID: ownerID, recording: false)
        #expect(
            driver.events == [
                .category(false), .active(true), .active(false), .category(false), .active(true),
            ])
        coordinator.deactivate(ownerID: ownerID)
    }

    @Test func releasingDuringActivationCancelsTheStaleOwnerBeforeTheNextCanActivate() async throws {
        let gate = SessionActivationGate()
        let driver = SessionDriver(gate: gate)
        let coordinator = makeCoordinator(driver)
        let firstOwner = UUID()
        let secondOwner = UUID()

        let firstActivation = Task { try await coordinator.activate(ownerID: firstOwner, recording: false) }
        await gate.waitUntilActivationStarts()
        coordinator.deactivate(ownerID: firstOwner)
        let secondActivation = Task { try await coordinator.activate(ownerID: secondOwner, recording: true) }

        await gate.releaseActivation()
        await #expect(throws: CancellationError.self) { try await firstActivation.value }
        try await secondActivation.value

        #expect(
            driver.events == [
                .category(false), .active(true), .active(false), .category(true), .active(true),
            ])
        coordinator.deactivate(ownerID: secondOwner)
    }

    @Test func staleControllerActivationCannotReleaseItsReplacement() async throws {
        let gate = SessionActivationGate()
        let driver = SessionDriver(gate: gate)
        let coordinator = makeCoordinator(driver)
        let controller = AudioController(sessionCoordinator: coordinator)
        let oldActivation = Task { try await controller.activate(recording: false) }
        await gate.waitUntilActivationStarts()

        controller.stopPlayback()
        let replacement = Task {
            // The release task runs on MainActor after activate suspends.
            Task { await gate.releaseActivation() }
            try await controller.activate(recording: false)
        }
        await #expect(throws: CancellationError.self) { try await oldActivation.value }
        try await replacement.value
        await #expect(throws: AudioError.sessionInUse) {
            try await coordinator.activate(ownerID: UUID(), recording: false)
        }
        controller.close()
    }

    private func makeCoordinator(_ driver: SessionDriver) -> AudioSessionCoordinator {
        AudioSessionCoordinator(
            configureCategory: { try driver.configureCategory(recording: $0) },
            setActive: { await driver.setActive($0) }
        )
    }
}

@MainActor
private final class SessionDriver {
    enum Event: Equatable {
        case category(Bool)
        case active(Bool)
    }

    private(set) var events: [Event] = []
    private let gate: SessionActivationGate?
    var activationSucceeds: Bool

    init(gate: SessionActivationGate? = nil, activationSucceeds: Bool = true) {
        self.gate = gate
        self.activationSucceeds = activationSucceeds
    }

    func configureCategory(recording: Bool) throws {
        events.append(.category(recording))
    }

    func setActive(_ active: Bool) async -> Bool {
        events.append(.active(active))
        if active { await gate?.waitForRelease() }
        return !active || activationSucceeds
    }
}

private actor SessionActivationGate {
    private var started = false
    private var released = false
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    func waitForRelease() async {
        if released { return }
        started = true
        for waiter in startWaiters {
            waiter.resume()
        }
        startWaiters.removeAll()
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func waitUntilActivationStarts() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func releaseActivation() {
        released = true
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

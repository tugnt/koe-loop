import Observation

@Observable @MainActor
final class PracticeNavigationGuard {
    private(set) var protectsUnfinishedTake = false
    private(set) var exitRequestID = 0

    func updateTakeProtection(_ isProtected: Bool) {
        protectsUnfinishedTake = isProtected
    }

    func requestExitConfirmation() {
        guard protectsUnfinishedTake else { return }
        exitRequestID += 1
    }

    func rejectNavigationChangeIfNeeded() -> Bool {
        guard protectsUnfinishedTake else { return false }
        requestExitConfirmation()
        return true
    }
}

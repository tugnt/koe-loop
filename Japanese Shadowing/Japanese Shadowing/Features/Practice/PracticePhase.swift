enum PracticePhase: Equatable {
    case ready
    case startingPlayback
    case listening
    case startingRecording
    case recording
    case finalizing
    case reviewing
    case saving
    case completed
    case failure(String)

    var protectsUnfinishedTake: Bool {
        switch self {
        case .startingRecording, .recording, .finalizing, .reviewing, .saving:
            true
        default:
            false
        }
    }
}

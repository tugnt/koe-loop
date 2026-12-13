import Foundation
import OSLog
import Observation

private let logger = Logger(subsystem: AppLogging.subsystem, category: "Lessons")

private func logLoadFailure(_ step: String, _ error: Error, since started: ContinuousClock.Instant) {
    let failure = error as NSError
    let code: Int
    if case LessonProviderError.httpStatus(let status) = error { code = status } else { code = failure.code }
    let elapsed = started.duration(to: .now)
    logger.error(
        "\(step, privacy: .public) failed (\(failure.domain, privacy: .public) \(code); \(error.localizedDescription, privacy: .private)) after \(elapsed.description, privacy: .public)"
    )
}

enum LessonLoadState {
    case loading
    case content([LessonSummary])
    case empty
    case failure
}

@Observable @MainActor
final class LessonsViewModel {
    private(set) var state: LessonLoadState = .loading
    private(set) var refreshFailed = false
    private let provider: any LessonProviding
    private var requestID = UUID()

    init(provider: any LessonProviding) { self.provider = provider }

    func load() async {
        let started = ContinuousClock.now
        let id = UUID()
        requestID = id
        let hasContent: Bool
        if case .content = state { hasContent = true } else { hasContent = false }
        if !hasContent { state = .loading }
        refreshFailed = false

        do {
            let lessons = try await provider.loadLessons()
            guard requestID == id, !Task.isCancelled else { return }
            state = lessons.isEmpty ? .empty : .content(lessons)
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            logLoadFailure("load catalog", error, since: started)
            if hasContent {
                refreshFailed = true
            } else {
                state = .failure
            }
        }
    }
}

enum LessonDetailLoadState {
    case loading
    case content(LessonDetail)
    case failure
}

@Observable @MainActor
final class LessonDetailViewModel {
    private(set) var state: LessonDetailLoadState = .loading
    private let lessonID: Int
    private let provider: any LessonProviding
    private var requestID = UUID()

    init(lessonID: Int, provider: any LessonProviding) {
        self.lessonID = lessonID
        self.provider = provider
    }

    func load() async {
        let started = ContinuousClock.now
        let id = UUID()
        requestID = id
        state = .loading

        do {
            let detail = try await provider.loadLesson(id: lessonID)
            guard requestID == id, !Task.isCancelled else { return }
            state = .content(detail)
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            logLoadFailure("load lesson", error, since: started)
            state = .failure
        }
    }
}

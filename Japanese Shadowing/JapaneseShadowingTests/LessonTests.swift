import Foundation
import Testing

@testable import Japanese_Shadowing

struct LessonTests {
    @Test @MainActor func interfaceLanguageSelectsCatalogTranslation() {
        #expect(AppCopy.text("Lessons", language: .japanese) == "レッスン")
        #expect(AppCopy.text("Lessons", language: .english) == "Lessons")
    }

    @Test func twoDialoguesUseDifferentRangesFromOneTrack() throws {
        let clips = PracticeTestData.dialogues.compactMap { PracticeTestData.part.practiceClip(for: $0) }
        try #require(clips.count == 2)
        #expect(clips[0].audioURL == clips[1].audioURL)
        #expect(clips[0].range == 0.5...1.5)
        #expect(clips[1].range == 2...4)
    }

    @Test func detailKeepsDatabaseIDSeparateFromLessonNumber() throws {
        let json = """
            {"id":7,"lesson_no":8,"title_vi":"","topic":{"ja":"会話","vi":""},"parts":[]}
            """
        let detail = try JSONDecoder().decode(LessonDetail.self, from: Data(json.utf8))
        #expect(detail.id == 7)
        #expect(detail.lessonNo == 8)
    }

    @Test func invalidTimingsAndDirectionsDoNotExpandClip() {
        func line(_ id: Int, _ start: Double?, _ end: Double?, direction: Bool = false) -> DialogueLine {
            DialogueLine(
                id: id, order: id, speaker: "", textJa: "", kana: "", vi: "",
                startSec: start, endSec: end, isDirection: direction)
        }
        let dialogue = Dialogue(
            id: 1, externalID: "1", dialogueNo: 1, trackID: 1,
            titleJa: nil, titleVi: nil,
            lines: [
                line(1, 4, 7), line(2, 1, 15, direction: true),
                line(3, nil, 100), line(4, -1, 2), line(5, 100, 99),
            ])
        #expect(dialogue.clipRange == 4...7)
        #expect(dialogue.spokenLines.map(\.id) == [1, 3, 4, 5])
    }

    @Test @MainActor func staleCatalogResponseCannotOverwriteCurrentState() async {
        let provider = ControlledProvider()
        let model = LessonsViewModel(provider: provider)

        let first = Task { await model.load() }
        await provider.awaitRequest(1)
        let second = Task { await model.load() }
        await provider.awaitRequest(2)

        await provider.respond(to: 2, lessonID: 8)
        await second.value
        await provider.respond(to: 1, lessonID: 1)
        await first.value

        guard case .content(let lessons) = model.state else {
            Issue.record("Expected the current catalog")
            return
        }
        #expect(lessons.map(\.id) == [8])
    }

    @Test @MainActor func initialCatalogFailurePublishesTheRecoverableFailureState() async {
        let provider = ControlledProvider()
        let model = LessonsViewModel(provider: provider)
        let load = Task { await model.load() }
        await provider.awaitRequest(1)

        await provider.reject(request: 1)
        await load.value

        guard case .failure = model.state else {
            Issue.record("Expected the initial load failure state")
            return
        }
    }

    @Test @MainActor func refreshKeepsVisibleCatalogWhenTheRequestFails() async {
        let provider = ControlledProvider()
        let model = LessonsViewModel(provider: provider)
        let initial = Task { await model.load() }
        await provider.awaitRequest(1)
        await provider.respond(to: 1, lessonID: 1)
        await initial.value

        let refresh = Task { await model.load() }
        await provider.awaitRequest(2)
        guard case .content(let visible) = model.state else {
            Issue.record("Expected the catalog to stay visible during refresh")
            await provider.reject(request: 2)
            await refresh.value
            return
        }
        #expect(visible.map(\.id) == [1])
        await provider.reject(request: 2)
        await refresh.value
        #expect(model.refreshFailed)
        guard case .content(let retained) = model.state else {
            Issue.record("Expected the catalog to stay visible after the failed refresh")
            return
        }
        #expect(retained.map(\.id) == [1])
    }

}

private actor ControlledProvider: LessonProviding {
    private var requests: [CheckedContinuation<[LessonSummary], Error>] = []
    private var observers: [Int: CheckedContinuation<Void, Never>] = [:]

    func loadLessons() async throws -> [LessonSummary] {
        try await withCheckedThrowingContinuation { continuation in
            requests.append(continuation)
            observers.removeValue(forKey: requests.count)?.resume()
        }
    }

    func loadLesson(id: Int) async throws -> LessonDetail {
        throw LessonProviderError.httpStatus(404)
    }

    func awaitRequest(_ count: Int) async {
        if requests.count >= count { return }
        await withCheckedContinuation { observers[count] = $0 }
    }

    func reject(request number: Int) {
        requests[number - 1].resume(throwing: URLError(.notConnectedToInternet))
    }

    func respond(to number: Int, lessonID: Int) {
        requests[number - 1].resume(returning: [
            LessonSummary(
                id: lessonID, lessonNo: lessonID, slug: nil, titleVi: "", topicJa: "", topicVi: "",
                totalParts: 1, totalItems: 1, totalDurationSec: 10)
        ])
    }
}

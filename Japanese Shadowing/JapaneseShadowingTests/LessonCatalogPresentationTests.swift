import Foundation
import Testing

@testable import Japanese_Shadowing

@MainActor
struct LessonCatalogPresentationTests {
    @Test func mapsCategoriesByAPISlugAndSupportsMissingSlugs() throws {
        let payload = """
            {"id":7,"lesson_no":8,"slug":"bai-8","title_vi":"","topic_ja":"長い会話・スピーチなど",
             "topic_vi":"","total_parts":8,"total_items":8,"total_duration_sec":994}
            """
        let summary = try JSONDecoder().decode(LessonSummary.self, from: Data(payload.utf8))
        #expect(LessonCategory(slug: summary.slug) == .speeches)
        #expect(LessonCategory(slug: summary.slug).symbol == "waveform")

        let olderPayload = payload.replacingOccurrences(of: "\"slug\":\"bai-8\",", with: "")
        let olderSummary = try JSONDecoder().decode(LessonSummary.self, from: Data(olderPayload.utf8))
        #expect(LessonCategory(slug: olderSummary.slug) == .other)
        #expect(LessonCategory(slug: "future-topic") == .other)
    }

    @Test func formatsCompactMetadataInTheSelectedLanguage() {
        #expect(LessonCatalogCopy.dialogueCount(1, language: .english) == "1 dialogue")
        #expect(LessonCatalogCopy.dialogueCount(39, language: .japanese) == "会話39件")
        #expect(LessonCatalogCopy.audioDuration(780, language: .english).contains("13 min"))
        #expect(LessonCatalogCopy.audioDuration(780, language: .japanese).contains("13分"))
        #expect(LessonCatalogCopy.audioDuration(45, language: .english).contains("45 sec"))
    }

    @Test func progressUsesDistinctDialoguesAndLatestAvailableLesson() {
        let history = [
            completion(lessonID: 2, dialogue: "a", timestamp: 10),
            completion(lessonID: 1, dialogue: "a", timestamp: 20),
            completion(lessonID: 1, dialogue: "a", timestamp: 30),
            completion(lessonID: 1, dialogue: "b", timestamp: 40),
            completion(lessonID: 100, dialogue: "unlisted", timestamp: 50),
        ]
        let first = lesson(id: 1, total: 3)
        let second = lesson(id: 2, total: 1)
        let unpracticed = lesson(id: 3, total: 1)
        let snapshot = LessonPracticeSnapshot(lessons: [second, unpracticed, first], completions: history)

        #expect(snapshot.latestLesson?.id == first.id)
        #expect(snapshot.progress(for: first) == LessonPracticeProgress(practiced: 2, total: 3))
        #expect(snapshot.progress(for: first)?.remaining == 1)
        #expect(snapshot.progress(for: first)?.label(language: .japanese) == "全3件中2件を練習済み")
        #expect(snapshot.progress(for: second)?.remaining == 0)
        #expect(snapshot.progress(for: unpracticed) == nil)
    }

    @Test func omitsRemainingCountWhenHistoryExceedsCurrentCatalogTotal() {
        let progress = LessonPracticeProgress(practiced: 4, total: 3)
        #expect(progress.remaining == nil)
        #expect(progress.label(language: .english) == "4 dialogues practiced")
    }

    private func lesson(id: Int, total: Int) -> LessonSummary {
        LessonSummary(
            id: id, lessonNo: id, slug: nil, titleVi: "", topicJa: "会話", topicVi: "",
            totalParts: 1, totalItems: total, totalDurationSec: 120)
    }

    private func completion(lessonID: Int, dialogue: String, timestamp: TimeInterval) -> PracticeCompletion {
        PracticeCompletion(
            id: UUID(), lessonID: lessonID, lessonNo: lessonID, dialogueExternalID: dialogue,
            completedAt: Date(timeIntervalSince1970: timestamp))
    }
}

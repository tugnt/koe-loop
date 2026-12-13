import Foundation
import Testing

@testable import Japanese_Shadowing

@MainActor
struct LessonDetailPresentationTests {
    @Test func progressUsesCurrentDialogueIdentitiesAndChoosesTheNextPlayableItemInAPIOrder() throws {
        let (lesson, clip) = makeLesson()
        let view = LessonDetailPresentation(
            lesson: lesson,
            completions: [
                completion(lessonID: 7, externalID: "done"),
                completion(lessonID: 7, externalID: "done"),
                completion(lessonID: 7, externalID: "removed"),
                completion(lessonID: 8, externalID: "next"),
            ])

        #expect(view.progress == LessonPracticeProgress(practiced: 1, total: 3))
        #expect(view.groups.map(\.id) == [21, 11])
        let items = view.groups.flatMap(\.dialogues)
        #expect(items.map(\.id) == [30, 9, 20])
        #expect(items.map(\.number) == [1, 2, 1])
        #expect(items.map(\.completed) == [true, false, false])
        #expect(items[1].destination == nil)
        let next = try #require(view.nextPractice)
        #expect(next.lessonID == 7)
        #expect(next.lessonNo == 8)
        #expect(next.clip == clip)
        #expect(next.clip?.range == 8...18)
    }

    @Test func firstVisitHasNoProgressOrContinueAction() {
        let (lesson, _) = makeLesson()
        let view = LessonDetailPresentation(
            lesson: lesson, completions: [completion(lessonID: 7, externalID: "removed")])
        #expect(view.progress == nil)
        #expect(view.nextPractice == nil)
    }

    @Test func presentsJapaneseTranscriptAndLocalizedMetadataWithoutChangingTheClip() throws {
        let (lesson, clip) = makeLesson()
        let view = LessonDetailPresentation(lesson: lesson, completions: [])
        let item = try #require(view.groups.last?.dialogues.first)
        #expect(item.transcriptPreview == "最初の文。　次の文！")
        #expect(item.destination?.dialogue.lines == clip.dialogue.lines)
        #expect(item.lineCount == 3)
        #expect(item.title(language: .japanese) == "会話 1")
        #expect(item.metadata(language: .japanese) == "0:10 · 3行")
        #expect(item.metadata(language: .english) == "0:10 · 3 lines")
        let unavailable = view.groups[0].dialogues[1]
        #expect(unavailable.transcriptPreview == nil)
        #expect(unavailable.metadata(language: .english) == "0 lines")
    }

    @Test func localizesKnownDifficultyLabelsAndPreservesChapterTextFromTheAPI() {
        let (lesson, _) = makeLesson()
        let view = LessonDetailPresentation(lesson: lesson, completions: [])
        #expect(view.groups[0].heading(language: .english) == "Part 1")
        #expect(view.groups[0].difficulty(language: .english) == "Intermediate")
        #expect(view.groups[0].heading(language: .japanese) == "パート1")
        #expect(view.groups[0].difficulty(language: .japanese) == "中級")
        #expect(view.groups[1].heading(language: .english) == "Part 2")
        #expect(view.groups[1].difficulty(language: .english) == "Chuyện tình yêu")
    }

    private func makeLesson() -> (LessonDetail, PracticeClip) {
        let url = PracticeTestData.audioURL
        let track = AudioTrack(id: 1, audioURL: url, durationSec: 60)
        let done = Dialogue(
            id: 30, externalID: "done", dialogueNo: 1, trackID: 1, titleJa: "話題", titleVi: nil,
            lines: [line(1, "会話", from: 3, to: 5)])
        let unavailable = Dialogue(
            id: 9, externalID: "missing", dialogueNo: 2, trackID: 2, titleJa: nil, titleVi: nil, lines: [])
        let next = Dialogue(
            id: 20, externalID: "next", dialogueNo: 1, trackID: 1, titleJa: " ", titleVi: nil,
            lines: [
                line(2, "方向", from: 1, to: 50, direction: true),
                line(3, "最初の文。", from: 8, to: 10),
                line(4, "次の文！", from: 12, to: 15),
                line(5, "最後の文。", from: 16, to: 18),
            ])
        let parts = [
            LessonPart(
                id: 21, partNo: 1, title: "Phần 1 · Trung cấp", tracks: [track], dialogues: [done, unavailable]),
            LessonPart(id: 11, partNo: 2, title: "Phần 2 · Chuyện tình yêu", tracks: [track], dialogues: [next]),
        ]
        return (
            LessonDetail(
                id: 7, lessonNo: 8, titleVi: "Hội thoại", topic: Topic(ja: "会話", vi: "Hội thoại"), parts: parts),
            PracticeClip(dialogue: next, audioURL: url, range: 8...18)
        )
    }

    private func line(_ id: Int, _ text: String, from start: Double, to end: Double, direction: Bool = false)
        -> DialogueLine
    {
        DialogueLine(
            id: id, order: id, speaker: "", textJa: text, kana: "", vi: "", startSec: start, endSec: end,
            isDirection: direction)
    }

    private func completion(lessonID: Int, externalID: String) -> PracticeCompletion {
        PracticeCompletion(
            id: UUID(), lessonID: lessonID, lessonNo: 8, dialogueExternalID: externalID,
            completedAt: Date(timeIntervalSince1970: 1_760_000_000))
    }
}

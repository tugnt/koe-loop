#if DEBUG
    import SwiftUI

    #Preview("Detail · Multiple parts · Practiced") {
        DetailPreview.screen(.content(DetailPreview.lesson), completions: [DetailPreview.completion])
    }

    #Preview("Detail · Long title and translation · Dark · Accessibility") {
        DetailPreview.screen(.content(DetailPreview.longLesson), language: .english)
            .preferredColorScheme(.dark)
            .dynamicTypeSize(.accessibility3)
    }

    #Preview("Detail · Loading") {
        DetailPreview.screen(.loading)
    }

    #Preview("Detail · Empty") {
        DetailPreview.screen(.content(DetailPreview.makeLesson(topic: DetailPreview.topic, parts: [])))
    }

    #Preview("Detail · Connection error") {
        DetailPreview.screen(.failure, language: .english)
    }

    @MainActor
    private enum DetailPreview {
        static let topic = Topic(
            ja: "家族・夫婦・恋人との会話",
            vi: "Hội thoại giữa các thành viên trong gia đình, vợ chồng, người yêu")
        static let summary = LessonSummary(
            id: 1, lessonNo: 1, slug: "bai-1", titleVi: topic.vi,
            topicJa: topic.ja, topicVi: topic.vi, totalParts: 2,
            totalItems: 3, totalDurationSec: 740)
        static let completion = PracticeCompletion(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)),
            lessonID: 1, lessonNo: 1, dialogueExternalID: "preview-1",
            completedAt: Date(timeIntervalSince1970: 1_760_000_000)
        )

        static let parts = [
            LessonPart(
                id: 1, partNo: 1, title: "Phần 1 · Trung cấp",
                tracks: [
                    AudioTrack(id: 1, audioURL: URL(string: "https://example.invalid/preview.mp3")!, durationSec: 60)
                ],
                dialogues: [
                    dialogue(id: 1, number: 1, texts: ["早くかたづけなさい。", "わかってるって。今やろうって思ったのに！"]),
                    dialogue(id: 2, number: 2, texts: ["雨降ってきそうだよ。", "傘持ってったら？"]),
                ]),
            LessonPart(
                id: 2, partNo: 2, title: "Phần 2 · Thượng cấp", tracks: [],
                dialogues: [dialogue(id: 3, number: 1, texts: [])]),
        ]

        static let lesson = makeLesson(topic: topic, parts: parts)
        static let longLesson = makeLesson(
            topic: Topic(
                ja: "家族・夫婦・恋人と気持ちを伝え合うための長い日本語の会話",
                vi:
                    "Luyện tập các đoạn hội thoại dài để chia sẻ suy nghĩ và cảm xúc bằng tiếng Nhật với người thân trong gia đình, vợ chồng và người yêu."
            ),
            parts: parts
        )

        static func screen(
            _ state: LessonDetailLoadState, completions: [PracticeCompletion] = [],
            language: AppLanguage = .japanese
        ) -> some View {
            NavigationStack {
                LessonDetailContent(
                    summary: summary, state: state, completions: completions,
                    language: language, retry: {})
            }
            .tint(Theme.ink)
            .environment(\.locale, language.locale)
        }

        static func makeLesson(topic: Topic, parts: [LessonPart]) -> LessonDetail {
            LessonDetail(id: 1, lessonNo: 1, titleVi: topic.vi, topic: topic, parts: parts)
        }

        private static func dialogue(id: Int, number: Int, texts: [String]) -> Dialogue {
            Dialogue(
                id: id, externalID: "preview-\(id)", dialogueNo: number, trackID: 1, titleJa: nil, titleVi: nil,
                lines: texts.enumerated().map { index, text in
                    DialogueLine(
                        id: id * 10 + index, order: index, speaker: "", textJa: text, kana: "", vi: "",
                        startSec: Double(index) * 5, endSec: Double(index + 1) * 5, isDirection: false)
                })
        }
    }
#endif

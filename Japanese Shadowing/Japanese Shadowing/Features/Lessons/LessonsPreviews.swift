#if DEBUG
    import SwiftUI

    #Preview("Catalog · First session") {
        LessonsPreview.screen(.content(LessonsPreview.catalog), language: .english)
    }

    #Preview("Catalog · Practice history") {
        LessonsPreview.screen(.content(LessonsPreview.catalog), completions: LessonsPreview.completions)
    }

    #Preview("Catalog · Long titles · Dark · Accessibility") {
        LessonsPreview.screen(
            .content([LessonsPreview.longTitle] + LessonsPreview.catalog),
            completions: LessonsPreview.completions
        )
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility3)
    }

    #Preview("Loading") {
        LessonsPreview.screen(.loading)
    }

    #Preview("Empty") {
        LessonsPreview.screen(.empty)
    }

    #Preview("Connection error") {
        LessonsPreview.screen(.failure)
    }

    @MainActor
    private enum LessonsPreview {
        static let catalog = [
            lesson(id: 1, slug: "bai-1", title: "家族・夫婦・恋人との会話", count: 38, duration: 740),
            lesson(id: 2, slug: "bai-2", title: "親しい友達との会話", count: 39, duration: 780),
            lesson(id: 3, slug: "bai-3", title: "知人や近所の人などとの会話", count: 39, duration: 820),
            lesson(id: 4, slug: "bai-4", title: "医者や店員などとの会話", count: 23, duration: 574),
        ]

        static let longTitle = lesson(
            id: 8, slug: "bai-8",
            title: "長い会話・スピーチなど、日本語で気持ちや考えを伝える練習",
            count: 8, duration: 994)

        static let completions = [
            PracticeCompletion(
                id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)),
                lessonID: 2, lessonNo: 2, dialogueExternalID: "preview-dialogue",
                completedAt: Date(timeIntervalSince1970: 1_760_000_000))
        ]

        static func screen(
            _ state: LessonLoadState, completions: [PracticeCompletion] = [],
            language: AppLanguage = .japanese
        ) -> some View {
            NavigationStack {
                LessonsScreen(
                    state: state, refreshFailed: false, completions: completions,
                    language: language, refresh: {})
            }
            .tint(Theme.ink)
            .environment(\.locale, language.locale)
        }

        private static func lesson(id: Int, slug: String, title: String, count: Int, duration: Double) -> LessonSummary
        {
            LessonSummary(
                id: id, lessonNo: id, slug: slug, titleVi: "", topicJa: title, topicVi: "",
                totalParts: 1, totalItems: count, totalDurationSec: duration)
        }
    }
#endif

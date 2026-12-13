import SwiftUI

struct LessonsScreen: View {
    let state: LessonLoadState
    let refreshFailed: Bool
    let completions: [PracticeCompletion]
    let language: AppLanguage
    let refresh: @Sendable () async -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(AppCopy.text("Build confidence in Japanese, one conversation at a time.", language: language))
                    .font(.body)
                    .foregroundStyle(LessonCatalogPalette.secondaryText)
                    .padding(.top, 3)
                    .padding(.bottom, 18)

                switch state {
                case .loading:
                    ProgressView(AppCopy.text("Loading lessons", language: language))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                case .empty:
                    ContentUnavailableView(AppCopy.text("No lessons yet", language: language), systemImage: "book")
                        .frame(maxWidth: .infinity)
                case .failure:
                    ContentUnavailableView {
                        Label(AppCopy.text("Couldn't connect", language: language), systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(AppCopy.text("Check your connection and try again.", language: language))
                    } actions: {
                        Button(AppCopy.text("Retry", language: language)) { Task { await refresh() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                case .content(let lessons):
                    catalog(lessons)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollBounceBehavior(.always)
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle(AppCopy.text("Lessons", language: language))
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await refresh() }
    }

    @ViewBuilder
    private func catalog(_ lessons: [LessonSummary]) -> some View {
        let practice = LessonPracticeSnapshot(lessons: lessons, completions: completions)
        if refreshFailed {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(AppCopy.text("Couldn't refresh lessons.", language: language))
                    .font(.subheadline)
                Spacer(minLength: 0)
                Button(AppCopy.text("Retry", language: language)) { Task { await refresh() } }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
            .padding(.bottom, 10)
        }

        if let lesson = practice.latestLesson, let progress = practice.progress(for: lesson) {
            NavigationLink(value: lesson) {
                ContinueLearningCard(lesson: lesson, progress: progress, language: language)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 22)
        }

        Text(AppCopy.text("Lesson library", language: language))
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 9)

        ForEach(lessons) { lesson in
            NavigationLink(value: lesson) {
                LessonCard(lesson: lesson, progress: practice.progress(for: lesson), language: language)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
        }
    }
}

private struct ContinueLearningCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let lesson: LessonSummary
    let progress: LessonPracticeProgress
    let language: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(AppCopy.text("Continue learning", language: language), systemImage: "play.circle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LessonCatalogPalette.actionText)

            Text(LessonCatalogCopy.title(lesson, language: language))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)

            LessonProgressView(progress: progress, language: language)

            let layout =
                dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                if let remaining = progress.remaining, remaining > 0 {
                    Text(
                        AppCopy.text(
                            remaining == 1 ? "%lld dialogue left" : "%lld dialogues left",
                            language: language, remaining)
                    )
                    .font(.footnote)
                    .foregroundStyle(LessonCatalogPalette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 6) {
                    Text(AppCopy.text(progress.remaining == 0 ? "Practice again" : "Resume", language: language))
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LessonCatalogPalette.actionText)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 15).fill(Theme.surface)
                .overlay { RoundedRectangle(cornerRadius: 15).fill(Theme.hero) }
        }
        .contentShape(.rect(cornerRadius: 15))
        .accessibilityElement(children: .combine)
    }
}

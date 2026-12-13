import SwiftUI

struct LessonDetailScreen: View {
    let lessonSummary: LessonSummary
    let history: PracticeHistoryStore
    let language: AppLanguage
    @State private var model: LessonDetailViewModel

    init(
        lessonSummary: LessonSummary, provider: any LessonProviding, history: PracticeHistoryStore,
        language: AppLanguage
    ) {
        self.lessonSummary = lessonSummary
        self.history = history
        self.language = language
        _model = State(initialValue: LessonDetailViewModel(lessonID: lessonSummary.id, provider: provider))
    }

    var body: some View {
        LessonDetailContent(
            summary: lessonSummary, state: model.state, completions: history.completions,
            language: language, retry: { Task { await model.load() } }
        )
        .task {
            if case .loading = model.state { await model.load() }
        }
    }
}

struct LessonDetailContent: View {
    let summary: LessonSummary
    let state: LessonDetailLoadState
    let completions: [PracticeCompletion]
    let language: AppLanguage
    let retry: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                switch state {
                case .loading:
                    ProgressView(AppCopy.text("Loading lesson", language: language))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                case .failure:
                    ContentUnavailableView {
                        Label(
                            AppCopy.text("Couldn't load the lesson", language: language),
                            systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(AppCopy.text("Check your connection and try again.", language: language))
                    } actions: {
                        Button(AppCopy.text("Retry", language: language), action: retry)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                    .frame(maxWidth: .infinity)
                case .content(let lesson):
                    lessonContent(lesson)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollBounceBehavior(.always)
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle(AppCopy.text("Lesson details", language: language))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func lessonContent(_ lesson: LessonDetail) -> some View {
        let presentation = LessonDetailPresentation(lesson: lesson, completions: completions)
        let translation = [lesson.topic.vi, summary.topicVi].first {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        LessonOverviewCard(
            summary: summary, lesson: lesson, translation: translation,
            dialogueCount: presentation.dialogueCount, progress: presentation.progress,
            language: language
        )
        .detailRow(top: 14, bottom: 12)

        if let next = presentation.nextPractice {
            NavigationLink(value: next) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.forward").accessibilityHidden(true)
                    Text(AppCopy.text("Continue practice", language: language))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LessonCatalogPalette.actionText)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .detailRow(bottom: 6)
        }

        if presentation.dialogueCount == 0 {
            ContentUnavailableView(AppCopy.text("No dialogues yet", language: language), systemImage: "text.bubble")
                .detailRow(bottom: 0)
        } else {
            ForEach(presentation.groups) { group in
                LessonPartHeader(group: group, language: language)
                    .detailRow(bottom: 8)

                DialogueGroupCard(group: group, language: language)
                    .detailRow(bottom: 16)
            }
        }
    }
}

private struct LessonPartHeader: View {
    let group: LessonDetailPresentation.Group
    let language: AppLanguage

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                heading
                    .frame(maxWidth: .infinity, alignment: .leading)
                difficulty
            }

            VStack(alignment: .leading, spacing: 3) {
                heading
                difficulty
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var heading: some View {
        Text(group.heading(language: language))
            .font(.headline.weight(.semibold))
            .foregroundStyle(Theme.primaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var difficulty: some View {
        if let difficulty = group.difficulty(language: language) {
            Text(difficulty)
                .font(.subheadline)
                .foregroundStyle(LessonCatalogPalette.secondaryText)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DialogueGroupCard: View {
    let group: LessonDetailPresentation.Group
    let language: AppLanguage

    var body: some View {
        VStack(spacing: 0) {
            if group.dialogues.isEmpty {
                Text(AppCopy.text("No dialogues in this part", language: language))
                    .font(.subheadline)
                    .foregroundStyle(LessonCatalogPalette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }

            ForEach(group.dialogues) { item in
                if let destination = item.destination {
                    NavigationLink(value: destination) {
                        DialogueRow(item: item, language: language)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHint(AppCopy.text("Opens shadowing practice", language: language))
                } else {
                    DialogueRow(item: item, language: language)
                }

                if item.id != group.dialogues.last?.id {
                    Divider()
                        .padding(.leading, 52)
                        .padding(.trailing, 16)
                        .accessibilityHidden(true)
                }
            }
        }
        .background(Theme.surface, in: .rect(cornerRadius: 18))
    }
}

extension View {
    fileprivate func detailRow(top: CGFloat = 0, bottom: CGFloat = 8) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, top)
            .padding(.bottom, bottom)
    }
}

private struct LessonOverviewCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let summary: LessonSummary
    let lesson: LessonDetail
    let translation: String?
    let dialogueCount: Int
    let progress: LessonPracticeProgress?
    let language: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                LessonCategoryIcon(category: LessonCategory(slug: summary.slug))
                Text(title)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }

            if let translation {
                Text(translation)
                    .font(.subheadline)
                    .foregroundStyle(LessonCatalogPalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Rectangle()
                .fill(Theme.line)
                .frame(height: 1)
                .accessibilityHidden(true)

            metrics

            if let progress {
                LessonProgressView(progress: progress, language: language)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.surface, in: .rect(cornerRadius: 18))
    }

    private var title: String {
        let japaneseTitle = lesson.topic.ja.trimmingCharacters(in: .whitespacesAndNewlines)
        return japaneseTitle.isEmpty ? LessonCatalogCopy.title(summary, language: language) : japaneseTitle
    }

    @ViewBuilder
    private var metrics: some View {
        let values =
            [
                OverviewMetric(
                    id: "parts", value: lesson.parts.count.formatted(.number.locale(language.locale)),
                    label: AppCopy.text(lesson.parts.count == 1 ? "Part" : "Parts", language: language)),
                OverviewMetric(
                    id: "dialogues", value: dialogueCount.formatted(.number.locale(language.locale)),
                    label: AppCopy.text("Dialogues", language: language)),
            ]
            + (summary.totalDurationSec > 0
                ? [
                    OverviewMetric(
                        id: "duration",
                        value: LessonCatalogCopy.audioDuration(summary.totalDurationSec, language: language),
                        label: AppCopy.text("Duration", language: language))
                ]
                : [])

        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 12) {
                ForEach(values) { value in metric(value) }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 0) {
                    ForEach(values.indices, id: \.self) { index in
                        if index > 0 { metricDivider }
                        metric(values[index])
                    }
                }

                VStack(spacing: 12) {
                    ForEach(values) { value in metric(value) }
                }
            }
        }
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(width: 1, height: 42)
            .padding(.horizontal, 12)
            .accessibilityHidden(true)
    }

    private func metric(_ value: OverviewMetric) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(value.label)
                .font(.subheadline)
                .foregroundStyle(LessonCatalogPalette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct OverviewMetric: Identifiable {
    let id: String
    let value: String
    let label: String
}

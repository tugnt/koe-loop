import SwiftUI

struct LessonCard: View {
    let lesson: LessonSummary
    let progress: LessonPracticeProgress?
    let language: AppLanguage

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        LessonCategoryIcon(category: LessonCategory(slug: lesson.slug))
                        Spacer()
                        chevron
                    }
                    details
                }
            } else {
                HStack(alignment: .top, spacing: 13) {
                    LessonCategoryIcon(category: LessonCategory(slug: lesson.slug))
                    details.padding(.vertical, 2)
                    chevron.padding(.top, 15)
                }
            }
        }
        .padding(12)
        .background(Theme.surface, in: .rect(cornerRadius: 14))
        .contentShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(LessonCatalogCopy.title(lesson, language: language))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            metadata
            if let progress {
                LessonProgressView(progress: progress, language: language)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chevron: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(LessonCatalogPalette.secondaryText)
            .accessibilityHidden(true)
    }

    private var metadata: some View {
        let count = LessonCatalogCopy.dialogueCount(lesson.totalItems, language: language)
        let duration = LessonCatalogCopy.audioDuration(lesson.totalDurationSec, language: language)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text(count)
                Text("·").accessibilityHidden(true)
                Text(duration)
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 3) {
                Text(count)
                Text(duration)
            }
        }
        .font(.subheadline)
        .foregroundStyle(LessonCatalogPalette.secondaryText)
    }
}

struct LessonCategoryIcon: View {
    let category: LessonCategory

    var body: some View {
        Image(systemName: category.symbol)
            .font(.body.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(category.ink)
            .frame(width: 44, height: 44)
            .background(category.ink.opacity(0.12), in: .rect(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct LessonProgressView: View {
    let progress: LessonPracticeProgress
    let language: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(progress.label(language: language))
                .font(.footnote.weight(.medium))
                .foregroundStyle(LessonCatalogPalette.secondaryText)
            if progress.remaining != nil, progress.total > 0 {
                ProgressView(value: Double(progress.practiced), total: Double(progress.total))
                    .tint(Theme.ink)
                    .accessibilityHidden(true)
            }
        }
    }
}

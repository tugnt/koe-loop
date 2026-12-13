import SwiftUI

struct DialogueRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: LessonDetailPresentation.Item
    let language: AppLanguage

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(format: "%02d", locale: language.locale, item.number))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.ink)
                .fixedSize()
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 8) {
                    Text(item.title(language: language))
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if item.destination != nil {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(LessonCatalogPalette.secondaryText)
                            .accessibilityHidden(true)
                    }
                }

                Text(item.transcriptPreview ?? AppCopy.text("Transcript unavailable", language: language))
                    .font(.subheadline)
                    .foregroundStyle(LessonCatalogPalette.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)

                metadata
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var metadata: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(item.metadata(language: language))
                .foregroundStyle(LessonCatalogPalette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if item.completed {
                status("Practiced", icon: "checkmark.circle.fill")
                    .foregroundStyle(LessonCatalogPalette.actionText)
            }

            if item.destination == nil {
                status("Audio unavailable", icon: "speaker.slash")
                    .foregroundStyle(LessonCatalogPalette.secondaryText)
            }
        }
        .font(.footnote)
    }

    private func status(_ key: String, icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(AppCopy.text(key, language: language))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

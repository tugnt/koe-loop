import Foundation

struct LessonDetailPresentation {
    struct Group: Identifiable {
        let id: Int
        let number: Int
        let sourceTitle: String
        let dialogues: [Item]

        func heading(language: AppLanguage) -> String {
            let title = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let sourcePrefix = "Phần \(number)"
            let part = AppCopy.text("lessonDetail.partNumber", language: language, number)
            if title.isEmpty || title == sourcePrefix || title.hasPrefix(sourcePrefix + " · ") { return part }
            return title
        }

        func difficulty(language: AppLanguage) -> String? {
            let title = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let sourcePrefix = "Phần \(number) · "
            guard title.hasPrefix(sourcePrefix) else { return nil }

            let topic = String(title.dropFirst(sourcePrefix.count))
            switch topic {
            case "Trung cấp":
                return AppCopy.text("Intermediate", language: language)
            case "Thượng cấp":
                return AppCopy.text("Advanced", language: language)
            default:
                return topic
            }
        }
    }

    struct Item: Identifiable {
        let id: Int
        let number: Int
        let japaneseTitle: String?
        let transcriptPreview: String?
        let lineCount: Int
        let completed: Bool
        let destination: PracticeDestination?

        func title(language: AppLanguage) -> String {
            if let japaneseTitle, !japaneseTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return japaneseTitle
            }
            return AppCopy.text("lessonDetail.dialogueNumber", language: language, number)
        }

        func metadata(language: AppLanguage) -> String {
            let lines = AppCopy.text(lineCount == 1 ? "%lld line" : "%lld lines", language: language, lineCount)
            guard let range = destination?.clip?.range else { return lines }
            let duration = Duration.seconds((range.upperBound - range.lowerBound).rounded())
                .formatted(.time(pattern: .minuteSecond).locale(language.locale))
            return duration + " · " + lines
        }
    }

    let groups: [Group]
    let dialogueCount: Int
    let progress: LessonPracticeProgress?
    let nextPractice: PracticeDestination?

    init(lesson: LessonDetail, completions: [PracticeCompletion]) {
        let practiced = Set(completions.lazy.filter { $0.lessonID == lesson.id }.map(\.dialogueExternalID))
        let lessonTitle = lesson.topic.ja.isEmpty ? lesson.titleVi : lesson.topic.ja
        let totalDialogueCount = lesson.parts.reduce(0) { $0 + $1.dialogues.count }
        var dialoguePosition = 0
        groups = lesson.parts.map { part in
            let items = part.dialogues.map { dialogue in
                dialoguePosition += 1
                let spokenLines = dialogue.spokenLines
                let preview = spokenLines.lazy.map(\.textJa)
                    .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .prefix(2).joined(separator: "　")
                let clip = part.practiceClip(for: dialogue)
                let destination: PracticeDestination? =
                    if clip != nil || !preview.isEmpty {
                        PracticeDestination(
                            dialogue: dialogue, clip: clip, lessonID: lesson.id, lessonNo: lesson.lessonNo,
                            lessonTitle: lessonTitle, partNumber: part.partNo, partTitle: part.title,
                            dialoguePosition: dialoguePosition, dialogueCount: totalDialogueCount)
                    } else {
                        nil
                    }

                return Item(
                    id: dialogue.id, number: dialogue.dialogueNo, japaneseTitle: dialogue.titleJa,
                    transcriptPreview: preview.isEmpty ? nil : preview, lineCount: spokenLines.count,
                    completed: practiced.contains(dialogue.externalID), destination: destination)
            }
            return Group(id: part.id, number: part.partNo, sourceTitle: part.title, dialogues: items)
        }

        let items = groups.flatMap(\.dialogues)
        dialogueCount = items.count
        let completedCount = items.count(where: \.completed)
        progress = completedCount > 0 ? LessonPracticeProgress(practiced: completedCount, total: items.count) : nil
        nextPractice =
            completedCount > 0
            ? items.lazy.filter { !$0.completed }.compactMap(\.destination).first
            : nil
    }
}

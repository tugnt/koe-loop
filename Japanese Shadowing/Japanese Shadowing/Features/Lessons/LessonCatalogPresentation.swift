import SwiftUI

enum LessonCategory: String {
    case family = "bai-1"
    case friends = "bai-2"
    case neighbors = "bai-3"
    case services = "bai-4"
    case colleagues = "bai-5"
    case workplace = "bai-6"
    case speeches = "bai-8"
    case other

    init(slug: String?) {
        self = slug.flatMap(Self.init(rawValue:)) ?? .other
    }

    var symbol: String {
        switch self {
        case .family: "house"
        case .friends: "person.2"
        case .neighbors: "person.3"
        case .services: "bubble.left.and.bubble.right"
        case .colleagues: "briefcase"
        case .workplace: "person.crop.rectangle"
        case .speeches: "waveform"
        case .other: "text.bubble"
        }
    }

    var ink: Color {
        switch self {
        case .family: adaptiveInk(light: 0x9A3F60, dark: 0xF0A3BA)
        case .friends: Theme.ink
        case .neighbors: adaptiveInk(light: 0x246755, dark: 0x78CDB4)
        case .services: adaptiveInk(light: 0x875324, dark: 0xE8B177)
        case .colleagues: adaptiveInk(light: 0x266092, dark: 0x94C4F4)
        case .workplace: adaptiveInk(light: 0x704695, dark: 0xCFA6F2)
        case .speeches: adaptiveInk(light: 0x286971, dark: 0x7DCBD3)
        case .other: .secondary
        }
    }
}

enum LessonCatalogPalette {
    static let secondaryText = adaptiveInk(light: 0x565863, dark: 0xA4A6B0)
    static let actionText = adaptiveInk(light: 0x4C42C7, dark: 0xA0AAFF)
}

private func adaptiveInk(light: UInt32, dark: UInt32) -> Color {
    Color(
        uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                blue: Double(rgb & 255) / 255, alpha: 1)
        })
}

enum LessonCatalogCopy {
    static func title(_ lesson: LessonSummary, language: AppLanguage) -> String {
        if !lesson.topicJa.isEmpty { return lesson.topicJa }
        if !lesson.titleVi.isEmpty { return lesson.titleVi }
        return AppCopy.text("Lesson %lld", language: language, lesson.lessonNo)
    }

    static func dialogueCount(_ count: Int, language: AppLanguage) -> String {
        AppCopy.text(count == 1 ? "%lld dialogue" : "%lld dialogues", language: language, count)
    }

    static func audioDuration(_ seconds: Double, language: AppLanguage) -> String {
        let roundedSeconds = max(0, seconds.rounded())
        let duration =
            roundedSeconds >= 60
            ? Measurement(value: (seconds / 60).rounded(), unit: UnitDuration.minutes)
            : Measurement(value: roundedSeconds, unit: UnitDuration.seconds)
        return duration.formatted(
            .measurement(
                width: .abbreviated, usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(0))
            )
            .locale(language.locale))
    }
}

struct LessonPracticeProgress: Equatable {
    let practiced: Int
    let total: Int

    var remaining: Int? {
        guard practiced <= total else { return nil }
        return total - practiced
    }

    func label(language: AppLanguage) -> String {
        if remaining != nil {
            AppCopy.text("%lld of %lld dialogues practiced", language: language, practiced, total)
        } else {
            AppCopy.text(
                practiced == 1 ? "%lld dialogue practiced" : "%lld dialogues practiced",
                language: language, practiced)
        }
    }
}

struct LessonPracticeSnapshot {
    let latestLesson: LessonSummary?
    private let practicedCountByLesson: [Int: Int]

    init(lessons: [LessonSummary], completions: [PracticeCompletion]) {
        let lessonIDs = Set(lessons.map(\.id))
        var practicedByLesson: [Int: Set<String>] = [:]
        var latest: PracticeCompletion?
        for completion in completions where lessonIDs.contains(completion.lessonID) {
            practicedByLesson[completion.lessonID, default: []].insert(completion.dialogueExternalID)
            if latest.map({ completion.completedAt > $0.completedAt }) ?? true {
                latest = completion
            }
        }
        practicedCountByLesson = practicedByLesson.mapValues(\.count)
        latestLesson = lessons.first { $0.id == latest?.lessonID }
    }

    func progress(for lesson: LessonSummary) -> LessonPracticeProgress? {
        guard let practicedCount = practicedCountByLesson[lesson.id] else { return nil }
        return LessonPracticeProgress(practiced: practicedCount, total: lesson.totalItems)
    }
}

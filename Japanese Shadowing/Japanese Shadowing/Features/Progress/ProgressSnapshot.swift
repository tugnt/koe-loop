import Foundation

struct ProgressSnapshot {
    let weekStart: Date
    let weekDates: [Date]
    let dailyRecordingSeconds: Double
    let weeklyRecordingSeconds: [Double]
    let hasAnyHistory: Bool
    let lessonPractice: LessonPracticeSnapshot

    private let practiceDays: Set<Date>
    private let calendar: Calendar

    init(
        completions: [PracticeCompletion],
        lessons: [LessonSummary]?,
        calendar: Calendar,
        now: Date,
        weekOffset: Int
    ) {
        self.calendar = calendar
        hasAnyHistory = !completions.isEmpty
        lessonPractice = LessonPracticeSnapshot(lessons: lessons ?? [], completions: completions)

        let today = calendar.startOfDay(for: now)
        let currentWeekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let selectedWeekStart =
            calendar.date(byAdding: .weekOfYear, value: weekOffset, to: currentWeekStart)
            ?? currentWeekStart
        let selectedWeekDates = (0..<7).map { day in
            calendar.date(byAdding: .day, value: day, to: selectedWeekStart) ?? selectedWeekStart
        }
        weekStart = selectedWeekStart
        weekDates = selectedWeekDates

        let todayStart = calendar.startOfDay(for: today)
        let weekIndexByStart = Dictionary(
            uniqueKeysWithValues: weekDates.enumerated().map { index, date in
                (calendar.startOfDay(for: date), index)
            }
        )
        var dailySeconds = 0.0
        var weeklySeconds = Array(repeating: 0.0, count: weekDates.count)
        var recordedDays = Set<Date>()

        for completion in completions {
            let dayStart = calendar.startOfDay(for: completion.completedAt)
            recordedDays.insert(dayStart)

            guard let duration = completion.durationSeconds else { continue }
            if dayStart == todayStart {
                dailySeconds += duration
            }
            if let index = weekIndexByStart[dayStart] {
                weeklySeconds[index] += duration
            }
        }

        dailyRecordingSeconds = dailySeconds
        weeklyRecordingSeconds = weeklySeconds
        practiceDays = recordedDays
    }

    func hasPractice(on date: Date) -> Bool {
        practiceDays.contains(calendar.startOfDay(for: date))
    }
}

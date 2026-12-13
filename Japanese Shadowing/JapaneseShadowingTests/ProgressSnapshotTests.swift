import Foundation
import Testing

@testable import Japanese_Shadowing

@MainActor
struct ProgressSnapshotTests {
    @Test func emptyHistoryProducesSevenEmptyDaysAndNoLessonProgress() {
        let calendar = makeCalendar(timeZone: "UTC")
        let now = date(2026, 4, 8, 12, calendar: calendar)
        let snapshot = ProgressSnapshot(
            completions: [],
            lessons: [],
            calendar: calendar,
            now: now,
            weekOffset: 0
        )

        #expect(snapshot.weekDates.count == 7)
        #expect(calendar.component(.weekday, from: snapshot.weekStart) == 2)
        #expect(snapshot.dailyRecordingSeconds == 0)
        #expect(snapshot.weeklyRecordingSeconds == Array(repeating: 0, count: 7))
        #expect(!snapshot.hasAnyHistory)
        #expect(snapshot.lessonPractice.latestLesson == nil)
    }

    @Test func sumsEachAttemptButCountsDistinctDialoguesForLessonProgress() {
        let calendar = makeCalendar(timeZone: "UTC")
        let now = date(2026, 4, 8, 12, calendar: calendar)
        let attempts = [
            completion(id: 1, dialogue: "a", at: date(2026, 4, 8, 9, calendar: calendar), duration: 20),
            completion(id: 2, dialogue: "a", at: date(2026, 4, 8, 10, calendar: calendar), duration: 30),
            completion(id: 3, dialogue: "b", at: date(2026, 4, 8, 11, calendar: calendar), duration: nil),
        ]
        let snapshot = makeSnapshot(attempts, lessons: [lesson(id: 7)], calendar: calendar, now: now)

        #expect(snapshot.dailyRecordingSeconds == 50)
        #expect(snapshot.weeklyRecordingSeconds[2] == 50)
        #expect(snapshot.hasPractice(on: now))
        #expect(snapshot.lessonPractice.progress(for: lesson(id: 7)) == LessonPracticeProgress(practiced: 2, total: 4))
    }

    @Test func groupsByLocalDayAcrossTimeZoneAndDaylightSavingTransition() {
        let calendar = makeCalendar(timeZone: "America/Los_Angeles")
        let now = date(2026, 3, 8, 12, calendar: calendar)
        let previousDay = date(2026, 3, 7, 23, calendar: calendar)
        let afterMidnight = date(2026, 3, 8, 0, calendar: calendar)
        let snapshot = makeSnapshot(
            [
                completion(id: 1, at: previousDay, duration: 12),
                completion(id: 2, at: afterMidnight, duration: 18),
            ], calendar: calendar, now: now)

        #expect(snapshot.weekDates.count == 7)
        #expect(calendar.isDate(snapshot.weekDates[6], inSameDayAs: now))
        #expect(snapshot.weeklyRecordingSeconds[5] == 12)
        #expect(snapshot.weeklyRecordingSeconds[6] == 18)
        #expect(snapshot.dailyRecordingSeconds == 18)
        #expect(snapshot.hasPractice(on: afterMidnight))
        #expect(snapshot.hasPractice(on: previousDay))
        #expect(calendar.startOfDay(for: previousDay) != calendar.startOfDay(for: afterMidnight))
    }

    @Test func previousWeekUsesCalendarBoundariesAndExcludesCurrentWeek() {
        let calendar = makeCalendar(timeZone: "Asia/Tokyo")
        let now = date(2026, 1, 4, 12, calendar: calendar)
        let previousWeekCompletion = completion(
            id: 1,
            at: date(2025, 12, 24, 9, calendar: calendar),
            duration: 42
        )
        let currentWeekCompletion = completion(
            id: 2,
            at: date(2026, 1, 4, 9, calendar: calendar),
            duration: 10
        )

        let current = makeSnapshot([previousWeekCompletion, currentWeekCompletion], calendar: calendar, now: now)
        let previous = makeSnapshot(
            [previousWeekCompletion, currentWeekCompletion], calendar: calendar, now: now, weekOffset: -1
        )

        #expect(calendar.component(.yearForWeekOfYear, from: current.weekStart) == 2026)
        #expect(calendar.component(.weekOfYear, from: current.weekStart) == 1)
        #expect(current.weeklyRecordingSeconds[6] == 10)
        #expect(calendar.component(.yearForWeekOfYear, from: previous.weekStart) == 2025)
        #expect(calendar.component(.weekOfYear, from: previous.weekStart) == 52)
        #expect(previous.weeklyRecordingSeconds[2] == 42)
        #expect(previous.weeklyRecordingSeconds[6] == 0)
    }

    @Test func largeHistoryPreservesAttemptDurationsAndDistinctDialogueCounts() {
        let calendar = makeCalendar(timeZone: "UTC")
        let now = date(2026, 6, 17, 12, calendar: calendar)
        let sessionDate = date(2026, 6, 17, 9, calendar: calendar)
        let history = (0..<10_000).map { index in
            completion(id: index, dialogue: "dialogue-\(index % 100)", at: sessionDate, duration: 1)
        }
        let snapshot = makeSnapshot(history, lessons: [lesson(id: 7)], calendar: calendar, now: now)

        #expect(snapshot.dailyRecordingSeconds == 10_000)
        #expect(snapshot.weeklyRecordingSeconds[2] == 10_000)
        #expect(snapshot.lessonPractice.progress(for: lesson(id: 7))?.practiced == 100)
    }

    @Test func ignoresCompletionsForLessonsMissingFromTheCurrentCatalog() {
        let calendar = makeCalendar(timeZone: "UTC")
        let history = [completion(id: 1, at: date(2026, 4, 8, 9, calendar: calendar), duration: 10)]
        let snapshot = makeSnapshot(
            history, lessons: [lesson(id: 99)], calendar: calendar,
            now: date(2026, 4, 8, 12, calendar: calendar))

        #expect(snapshot.lessonPractice.latestLesson == nil)
        #expect(snapshot.lessonPractice.progress(for: lesson(id: 99)) == nil)
    }

    private func makeSnapshot(
        _ completions: [PracticeCompletion],
        lessons: [LessonSummary] = [],
        calendar: Calendar,
        now: Date,
        weekOffset: Int = 0
    ) -> ProgressSnapshot {
        ProgressSnapshot(
            completions: completions, lessons: lessons, calendar: calendar,
            now: now, weekOffset: weekOffset)
    }

    private func makeCalendar(timeZone: String) -> Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        return calendar
    }

    private func date(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int,
        calendar: Calendar
    ) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func lesson(id: Int) -> LessonSummary {
        LessonSummary(
            id: id, lessonNo: id, slug: nil, titleVi: "", topicJa: "会話", topicVi: "",
            totalParts: 1, totalItems: 4, totalDurationSec: 60)
    }

    private func completion(
        id: Int,
        dialogue: String = "dialogue",
        at: Date,
        duration: Double?
    ) -> PracticeCompletion {
        let highByte = UInt8((id >> 8) & 0xFF)
        let lowByte = UInt8(id & 0xFF)
        return PracticeCompletion(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, highByte, lowByte)),
            lessonID: 7, lessonNo: 7, dialogueExternalID: dialogue, completedAt: at,
            durationSeconds: duration
        )
    }
}

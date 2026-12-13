import SwiftUI

struct ProgressScreen: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let history: PracticeHistoryStore
    let lessonState: LessonLoadState
    let language: AppLanguage
    let refreshLessons: @Sendable () async -> Void
    let showLessons: () -> Void

    @State private var weekOffset = 0
    @State private var selectedDayIndex = Self.todayWeekdayIndex()
    @State private var showsAllLessons = false
    @State private var selectedDetail: ProgressSheetDetail?

    private let dailyGoalMinutes = 30

    private var weekCalendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        calendar.locale = language.locale
        return calendar
    }

    var body: some View {
        Group {
            if history.status == .unavailable || history.status == .savedButSnapshotUnavailable {
                ContentUnavailableView {
                    Label(
                        AppCopy.text("Practice history is unavailable", language: language),
                        systemImage: "externaldrive.badge.exclamationmark"
                    )
                } description: {
                    Text(historyUnavailableMessage)
                } actions: {
                    Button(AppCopy.text("Retry", language: language), systemImage: "arrow.clockwise") {
                        Task { await history.retryLoading() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.ink)
                }
                .padding(.horizontal, 20)
            } else if history.status != .ready {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                progressContent
            }
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle(AppCopy.text("Progress", language: language))
        .navigationBarTitleDisplayMode(.large)
    }

    private var progressContent: some View {
        let lessons: [LessonSummary]?
        if case .content(let loadedLessons) = lessonState {
            lessons = loadedLessons
        } else {
            lessons = nil
        }
        let snapshot = ProgressSnapshot(
            completions: history.completions,
            lessons: lessons,
            calendar: weekCalendar,
            now: .now,
            weekOffset: weekOffset
        )

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(
                    AppCopy.text("A little practice every day goes a long way.", language: language)
                )
                .font(.body)
                .foregroundStyle(LessonCatalogPalette.secondaryText)
                .padding(.top, 3)
                .padding(.bottom, 3)

                sectionHeading(AppCopy.text("Your practice", language: language))
                dailySummary(snapshot: snapshot)

                sectionHeading(AppCopy.text("This week", language: language))
                weeklySummary(snapshot: snapshot)

                HStack(alignment: .firstTextBaseline) {
                    Text(AppCopy.text("Lesson progress", language: language))
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if case .content(let lessons) = lessonState, lessons.count > 2 {
                        Button(
                            AppCopy.text(showsAllLessons ? "Show less" : "See all", language: language)
                        ) {
                            withAnimation(.snappy(duration: 0.2)) { showsAllLessons.toggle() }
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .frame(minHeight: 44)
                    }
                }
                .padding(.top, 23)
                .padding(.bottom, 8)

                lessonProgress(snapshot: snapshot)

                sectionHeading(AppCopy.text("Recent practice", language: language))
                recentPractice
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.always)
        .refreshable { await refreshLessons() }
        .sheet(item: $selectedDetail) { detail in
            ProgressDetailSheet(detail: detail, language: language)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private func dailySummary(snapshot: ProgressSnapshot) -> some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(spacing: 16))

        return layout {
            progressRing(snapshot: snapshot)
                .frame(width: 78, height: 78)

            VStack(alignment: .leading, spacing: 5) {
                Text(
                    AppCopy.text(
                        "%lld / %lld min", language: language,
                        Int((snapshot.dailyRecordingSeconds / 60).rounded()), dailyGoalMinutes)
                )
                .font(.title2.weight(.bold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)

                Text(AppCopy.text("Today's recording time", language: language))
                    .font(.subheadline)
                    .foregroundStyle(LessonCatalogPalette.secondaryText)

                Text(dailyGoalMessage(snapshot: snapshot))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var historyUnavailableMessage: String {
        if history.status == .savedButSnapshotUnavailable {
            return AppCopy.text(
                "Your practice was saved, but the history could not be refreshed. Try again.", language: language
            )
        }
        return AppCopy.text(
            "Your saved progress could not be loaded. Try again.", language: language
        )
    }

    private func progressRing(snapshot: ProgressSnapshot) -> some View {
        let dailyProgress = min(1, snapshot.dailyRecordingSeconds / Double(dailyGoalMinutes * 60))
        return ZStack {
            Circle()
                .stroke(Theme.line.opacity(0.32), lineWidth: 7)
            Circle()
                .trim(from: 0, to: dailyProgress)
                .stroke(Theme.ink, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((dailyProgress * 100).rounded()))%")
                .font(.headline.weight(.semibold).monospacedDigit())
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
        .accessibilityHidden(true)
    }

    private func dailyGoalMessage(snapshot: ProgressSnapshot) -> String {
        let remainingSeconds = max(0, Double(dailyGoalMinutes * 60) - snapshot.dailyRecordingSeconds)
        if remainingSeconds == 0 { return AppCopy.text("Daily goal reached", language: language) }
        if snapshot.dailyRecordingSeconds == 0 {
            if !snapshot.hasAnyHistory {
                return AppCopy.text("Complete a shadowing session to track recording time", language: language)
            }
            return AppCopy.text("Earlier sessions have no recording duration", language: language)
        }
        let remainingMinutes = Int(ceil(remainingSeconds / 60))
        return AppCopy.text("%lld min to your daily goal", language: language, remainingMinutes)
    }

    private func weeklySummary(snapshot: ProgressSnapshot) -> some View {
        VStack(spacing: 13) {
            HStack {
                Button {
                    weekOffset -= 1
                    if weekOffset == 0 { selectedDayIndex = Self.todayWeekdayIndex() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)
                .accessibilityLabel(AppCopy.text("Previous week", language: language))

                Spacer(minLength: 4)
                Text(weekRangeLabel(snapshot: snapshot))
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)

                Button {
                    weekOffset = min(0, weekOffset + 1)
                    if weekOffset == 0 { selectedDayIndex = Self.todayWeekdayIndex() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)
                .disabled(weekOffset == 0)
                .opacity(weekOffset == 0 ? 0.35 : 1)
                .accessibilityLabel(AppCopy.text("Next week", language: language))
            }

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(snapshot.weekDates.indices, id: \.self) { index in
                    dayButton(at: index, snapshot: snapshot)
                }
            }
            .padding(.top, 2)

            Text(selectedDaySummary(snapshot: snapshot))
                .font(.footnote)
                .foregroundStyle(LessonCatalogPalette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 1)
        }
        .padding(14)
        .background(Theme.surface, in: .rect(cornerRadius: 16))
    }

    private func dayButton(at index: Int, snapshot: ProgressSnapshot) -> some View {
        let date = snapshot.weekDates[index]
        let seconds = snapshot.weeklyRecordingSeconds[index]
        let isSelected = index == selectedDayIndex
        let maximum = max(30 * 60, snapshot.weeklyRecordingSeconds.max() ?? 0)
        let height = seconds == 0 ? 0 : max(4, 62 * seconds / maximum)

        return Button {
            selectedDayIndex = index
        } label: {
            VStack(spacing: 7) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Theme.line.opacity(0.2))
                    if height > 0 {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Theme.ink)
                            .frame(height: height)
                    }
                }
                .frame(width: 25, height: 62)
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(isSelected ? Theme.ink : .clear, lineWidth: 1.5)
                        .padding(.horizontal, -4)
                }

                Text(date.formatted(.dateTime.weekday(.narrow).locale(language.locale)))
                    .font(.caption2.weight(isSelected ? .bold : .regular))
                    .foregroundStyle(isSelected ? Theme.ink : LessonCatalogPalette.secondaryText)
            }
            .frame(maxWidth: .infinity, minHeight: 88)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).locale(language.locale)))
        .accessibilityValue(durationLabel(seconds))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selectedDaySummary(snapshot: ProgressSnapshot) -> String {
        let date = snapshot.weekDates[selectedDayIndex]
        let weekday = date.formatted(.dateTime.weekday(.wide).locale(language.locale))
        let seconds = snapshot.weeklyRecordingSeconds[selectedDayIndex]
        if seconds <= 0 {
            if snapshot.hasPractice(on: date) {
                return AppCopy.text("%@ · Practice logged, duration unavailable", language: language, weekday)
            }
            return AppCopy.text("%@ · No practice recorded", language: language, weekday)
        }
        return AppCopy.text("%@ · Recording time: %@", language: language, weekday, durationLabel(seconds))
    }

    private func weekRangeLabel(snapshot: ProgressSnapshot) -> String {
        guard let end = weekCalendar.date(byAdding: .day, value: 6, to: snapshot.weekStart) else { return "" }
        let startDay = snapshot.weekStart.formatted(.dateTime.day().locale(language.locale))
        let endDay = end.formatted(.dateTime.day().locale(language.locale))
        if weekCalendar.isDate(snapshot.weekStart, equalTo: end, toGranularity: .month) {
            let month = snapshot.weekStart.formatted(.dateTime.month(.abbreviated).locale(language.locale))
            return "\(month) \(startDay) – \(endDay)"
        }
        let start = snapshot.weekStart.formatted(.dateTime.month(.abbreviated).day().locale(language.locale))
        let finish = end.formatted(.dateTime.month(.abbreviated).day().locale(language.locale))
        return "\(start) – \(finish)"
    }

    @ViewBuilder
    private func lessonProgress(snapshot: ProgressSnapshot) -> some View {
        switch lessonState {
        case .loading:
            ProgressView(AppCopy.text("Loading lessons", language: language))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)

        case .empty:
            ContentUnavailableView(AppCopy.text("No lessons yet", language: language), systemImage: "book")

        case .failure:
            ContentUnavailableView {
                Label(AppCopy.text("Couldn't load lessons", language: language), systemImage: "wifi.exclamationmark")
            } description: {
                Text(AppCopy.text("Check your connection and try again.", language: language))
            } actions: {
                Button(AppCopy.text("Retry", language: language)) { Task { await refreshLessons() } }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }

        case .content(let lessons):
            if lessons.isEmpty {
                ContentUnavailableView(AppCopy.text("No lessons yet", language: language), systemImage: "book")
            } else {
                let visibleLessons = showsAllLessons ? lessons : Array(lessons.prefix(2))
                VStack(spacing: 0) {
                    ForEach(visibleLessons.indices, id: \.self) { index in
                        let lesson = visibleLessons[index]
                        let progress =
                            snapshot.lessonPractice.progress(for: lesson)
                            ?? LessonPracticeProgress(practiced: 0, total: lesson.totalItems)
                        ProgressLessonRow(lesson: lesson, progress: progress, language: language) {
                            selectedDetail = ProgressSheetDetail(
                                title: LessonCatalogCopy.title(lesson, language: language),
                                message: progress.label(language: language)
                            )
                        }
                        if index < visibleLessons.count - 1 {
                            Theme.line.frame(height: 1).padding(.leading, 67)
                        }
                    }
                }
                .padding(.horizontal, 13)
                .background(Theme.surface, in: .rect(cornerRadius: 16))
            }
        }
    }

    @ViewBuilder
    private var recentPractice: some View {
        if let completion = history.completions.first {
            let dialogueName = recentTitle(for: completion)
            let metadata = recentMetadata(for: completion)

            Button {
                let lesson =
                    completion.lessonTitle
                    ?? AppCopy.text("progress.lessonNumber", language: language, completion.lessonNo)
                selectedDetail = ProgressSheetDetail(title: dialogueName, message: "\(lesson) · \(metadata)")
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 42, height: 42)
                        .background(Theme.hero, in: .rect(cornerRadius: 11))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(dialogueName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(metadata)
                            .font(.footnote)
                            .foregroundStyle(LessonCatalogPalette.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(LessonCatalogPalette.secondaryText)
                        .accessibilityHidden(true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                .background(Theme.surface, in: .rect(cornerRadius: 16))
                .contentShape(.rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityHint(AppCopy.text("Shows practice details", language: language))
        } else {
            ContentUnavailableView {
                Label(
                    AppCopy.text("progress.emptyHistory", language: language),
                    systemImage: "chart.bar.xaxis")
            } description: {
                Text(AppCopy.text("Completed shadowing sessions will appear here.", language: language))
            } actions: {
                Button(AppCopy.text("Browse lessons", language: language), action: showLessons)
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }
        }
    }

    private func recentMetadata(for completion: PracticeCompletion) -> String {
        let day =
            Calendar.current.isDateInToday(completion.completedAt)
            ? AppCopy.text("Today", language: language)
            : completion.completedAt.formatted(.dateTime.month(.abbreviated).day().locale(language.locale))
        var parts = [day]
        if let seconds = completion.durationSeconds, seconds > 0 { parts.append(durationLabel(seconds)) }
        parts.append(AppCopy.text("progress.recording", language: language))
        return parts.joined(separator: " · ")
    }

    private func recentTitle(for completion: PracticeCompletion) -> String {
        if let title = completion.dialogueTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let number = completion.dialogueNo { return AppCopy.text("Dialogue %lld", language: language, number) }
        return AppCopy.text("Shadowing", language: language)
    }

    private func durationLabel(_ seconds: Double) -> String {
        let rounded = max(0, Int((seconds / 60).rounded()))
        if rounded > 0 { return AppCopy.text("%lld min", language: language, rounded) }
        return AppCopy.text("%lld sec", language: language, Int(seconds.rounded()))
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 23)
            .padding(.bottom, 9)
    }

    private static func todayWeekdayIndex() -> Int {
        let weekday = Calendar(identifier: .iso8601).component(.weekday, from: .now)
        return (weekday + 5) % 7
    }
}

private struct ProgressLessonRow: View {
    let lesson: LessonSummary
    let progress: LessonPracticeProgress
    let language: AppLanguage
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                LessonCategoryIcon(category: LessonCategory(slug: lesson.slug))

                VStack(alignment: .leading, spacing: 4) {
                    Text(LessonCatalogCopy.title(lesson, language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(progress.label(language: language))
                        .font(.footnote)
                        .foregroundStyle(LessonCatalogPalette.secondaryText)
                    if progress.total > 0 {
                        ProgressView(value: Double(progress.practiced), total: Double(progress.total))
                            .tint(Theme.ink)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(LessonCatalogPalette.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(AppCopy.text("Shows lesson progress", language: language))
    }
}

private struct ProgressSheetDetail: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

private struct ProgressDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let detail: ProgressSheetDetail
    let language: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(detail.title)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(detail.message)
                .font(.body)
                .foregroundStyle(LessonCatalogPalette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button(AppCopy.text("common.done", language: language)) { dismiss() }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Theme.actionFill, in: RoundedRectangle(cornerRadius: 15))
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.canvas.ignoresSafeArea())
    }
}

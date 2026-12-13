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
                        copy("練習履歴を読み込めません", "Practice history is unavailable"),
                        systemImage: "externaldrive.badge.exclamationmark"
                    )
                } description: {
                    Text(historyUnavailableMessage)
                } actions: {
                    Button(copy("再試行", "Retry"), systemImage: "arrow.clockwise") {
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
        .navigationTitle(copy("進捗", "Progress"))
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
                    copy(
                        "毎日の練習が、日本語を話す力につながります。",
                        "A little practice every day goes a long way.")
                )
                .font(.body)
                .foregroundStyle(LessonCatalogPalette.secondaryText)
                .padding(.top, 3)
                .padding(.bottom, 3)

                sectionHeading(copy("今日の練習", "Your practice"))
                dailySummary(snapshot: snapshot)

                sectionHeading(copy("今週", "This week"))
                weeklySummary(snapshot: snapshot)

                HStack(alignment: .firstTextBaseline) {
                    Text(copy("レッスンの進捗", "Lesson progress"))
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if case .content(let lessons) = lessonState, lessons.count > 2 {
                        Button(
                            copy(
                                showsAllLessons ? "表示を減らす" : "すべて表示",
                                showsAllLessons ? "Show less" : "See all")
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

                sectionHeading(copy("最近の練習", "Recent practice"))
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
                    copy(
                        "%lld / %lld 分", "%lld / %lld min",
                        Int((snapshot.dailyRecordingSeconds / 60).rounded()), dailyGoalMinutes)
                )
                .font(.title2.weight(.bold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)

                Text(copy("今日の録音時間", "Today's recording time"))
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
            return copy(
                "練習は保存されましたが、履歴を更新できませんでした。もう一度お試しください。",
                "Your practice was saved, but the history could not be refreshed. Try again."
            )
        }
        return copy(
            "保存データを読み込めませんでした。もう一度お試しください。",
            "Your saved progress could not be loaded. Try again."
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
        if remainingSeconds == 0 { return copy("今日の目標を達成しました", "Daily goal reached") }
        if snapshot.dailyRecordingSeconds == 0 {
            if !snapshot.hasAnyHistory {
                return copy(
                    "練習を完了すると録音時間を記録します",
                    "Complete a shadowing session to track recording time")
            }
            return copy(
                "以前の練習には録音時間の記録がありません",
                "Earlier sessions have no recording duration")
        }
        let remainingMinutes = Int(ceil(remainingSeconds / 60))
        return copy("目標まであと%lld分", "%lld min to your daily goal", remainingMinutes)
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
                .accessibilityLabel(copy("前の週", "Previous week"))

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
                .accessibilityLabel(copy("次の週", "Next week"))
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
                return copy("%@ · 練習済み（時間データなし）", "%@ · Practice logged, duration unavailable", weekday)
            }
            return copy("%@ · 練習記録なし", "%@ · No practice recorded", weekday)
        }
        return copy("%@ · 録音時間 %@", "%@ · Recording time: %@", weekday, durationLabel(seconds))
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
            ProgressView(copy("レッスンを読み込み中", "Loading lessons"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)

        case .empty:
            ContentUnavailableView(copy("レッスンがありません", "No lessons yet"), systemImage: "book")

        case .failure:
            ContentUnavailableView {
                Label(copy("レッスンを読み込めません", "Couldn't load lessons"), systemImage: "wifi.exclamationmark")
            } description: {
                Text(copy("接続を確認して、もう一度お試しください。", "Check your connection and try again."))
            } actions: {
                Button(copy("再試行", "Retry")) { Task { await refreshLessons() } }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }

        case .content(let lessons):
            if lessons.isEmpty {
                ContentUnavailableView(copy("レッスンがありません", "No lessons yet"), systemImage: "book")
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
                    ?? copy("レッスン %lld", "Lesson %lld", completion.lessonNo)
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
            .accessibilityHint(copy("練習の詳細を表示します", "Shows practice details"))
        } else {
            ContentUnavailableView {
                Label(copy("練習履歴はまだありません", "No completed sessions yet"), systemImage: "chart.bar.xaxis")
            } description: {
                Text(copy("練習を完了すると、ここに履歴が表示されます。", "Completed shadowing sessions will appear here."))
            } actions: {
                Button(copy("レッスンを見る", "Browse lessons"), action: showLessons)
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }
        }
    }

    private func recentMetadata(for completion: PracticeCompletion) -> String {
        let day =
            Calendar.current.isDateInToday(completion.completedAt)
            ? copy("今日", "Today")
            : completion.completedAt.formatted(.dateTime.month(.abbreviated).day().locale(language.locale))
        var parts = [day]
        if let seconds = completion.durationSeconds, seconds > 0 { parts.append(durationLabel(seconds)) }
        parts.append(copy("録音", "Recording"))
        return parts.joined(separator: " · ")
    }

    private func recentTitle(for completion: PracticeCompletion) -> String {
        if let title = completion.dialogueTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let number = completion.dialogueNo { return copy("会話 %lld", "Dialogue %lld", number) }
        return copy("シャドーイング", "Shadowing")
    }

    private func durationLabel(_ seconds: Double) -> String {
        let rounded = max(0, Int((seconds / 60).rounded()))
        if rounded > 0 { return copy("%lld分", "%lld min", rounded) }
        return copy("%lld秒", "%lld sec", Int(seconds.rounded()))
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 23)
            .padding(.bottom, 9)
    }

    private func copy(_ japanese: String, _ english: String) -> String {
        AppCopy.text(japanese, english, language: language)
    }

    private func copy(_ japanese: String, _ english: String, _ arguments: CVarArg...) -> String {
        AppCopy.text(japanese, english, language: language, arguments: arguments)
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
        .accessibilityHint(AppCopy.text("レッスンの進捗を表示", "Shows lesson progress", language: language))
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
            Button(AppCopy.text("完了", "Done", language: language)) { dismiss() }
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

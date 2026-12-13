import SwiftUI

struct AppRootView: View {
    @AppStorage("interfaceLanguage") private var languageCode = AppLanguage.japanese.rawValue
    @AppStorage("interfaceAppearance") private var appearance = AppAppearance.system
    @State private var tab = AppTab.lessons
    @State private var lessonsPath = NavigationPath()
    @State private var practiceNavigationGuard = PracticeNavigationGuard()
    @State private var model: LessonsViewModel
    @State private var history = PracticeHistoryStore()
    private let provider: any LessonProviding

    init(provider: any LessonProviding = LiveLessonProvider()) {
        self.provider = provider
        _model = State(initialValue: LessonsViewModel(provider: provider))
    }

    private var language: AppLanguage { AppLanguage(rawValue: languageCode) ?? .japanese }

    private var guardedLessonsPath: Binding<NavigationPath> {
        Binding(
            get: { lessonsPath },
            set: { newPath in
                if newPath.count != lessonsPath.count,
                    practiceNavigationGuard.rejectNavigationChangeIfNeeded()
                {
                    return
                }
                lessonsPath = newPath
            }
        )
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab(AppCopy.text("Lessons", language: language), systemImage: "book", value: .lessons) {
                NavigationStack(path: guardedLessonsPath) {
                    LessonsScreen(
                        state: model.state, refreshFailed: model.refreshFailed,
                        completions: history.completions, language: language, refresh: model.load
                    )
                    .navigationDestination(for: LessonSummary.self) { lesson in
                        LessonDetailScreen(
                            lessonSummary: lesson, provider: provider,
                            history: history, language: language)
                    }
                    .navigationDestination(for: PracticeDestination.self) { destination in
                        PracticeScreen(
                            destination: destination, language: language, history: history,
                            navigationGuard: practiceNavigationGuard)
                    }
                }
            }

            Tab(AppCopy.text("Progress", language: language), systemImage: "chart.bar.xaxis", value: .progress) {
                NavigationStack {
                    ProgressScreen(
                        history: history, lessonState: model.state, language: language,
                        refreshLessons: model.load
                    ) { tab = .lessons }
                }
            }

            Tab(AppCopy.text("Settings", language: language), systemImage: "gearshape", value: .settings) {
                NavigationStack {
                    Form {
                        Picker(AppCopy.text("Language", language: language), selection: $languageCode) {
                            ForEach(AppLanguage.allCases) { option in
                                Text(option.rawValue).tag(option.rawValue)
                            }
                        }
                        Picker(AppCopy.text("Appearance", language: language), selection: $appearance) {
                            ForEach(AppAppearance.allCases, id: \.self) { option in
                                Text(AppCopy.text(option.rawValue, language: language)).tag(option)
                            }
                        }
                        AudioCacheSettingsSection(language: language)
                    }
                    .navigationTitle(AppCopy.text("Settings", language: language))
                }
            }
        }
        .tint(Theme.ink)
        .environment(\.locale, language.locale)
        .preferredColorScheme(appearance.colorScheme)
        .task {
            async let lessons: Void = model.load()
            async let practiceHistory: Void = history.load()
            _ = await (lessons, practiceHistory)
        }
    }
}

private enum AppTab {
    case lessons, progress, settings
}

private enum AppAppearance: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

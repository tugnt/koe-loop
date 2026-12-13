import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case japanese = "日本語"
    case english = "English"

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: self == .japanese ? "ja" : "en") }
    var isJapanese: Bool { self == .japanese }
}

enum AppCopy {
    static func text(_ key: String, language: AppLanguage) -> String {
        let code = language.isJapanese ? "ja" : "en"
        let bundle = Bundle.main.url(forResource: code, withExtension: "lproj")
            .flatMap { Bundle(url: $0) }
        return bundle?.localizedString(forKey: key, value: key, table: "Localizable") ?? key
    }

    static func text(_ key: String, language: AppLanguage, _ arguments: CVarArg...) -> String {
        String(format: text(key, language: language), locale: language.locale, arguments: arguments)
    }

    static func text(_ ja: String, _ en: String, language: AppLanguage) -> String {
        language.isJapanese ? ja : en
    }

    static func text(_ ja: String, _ en: String, language: AppLanguage, arguments: [CVarArg]) -> String {
        String(format: text(ja, en, language: language), locale: language.locale, arguments: arguments)
    }
}

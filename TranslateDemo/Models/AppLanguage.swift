import Foundation

enum AppLanguage: String, CaseIterable, Codable, Hashable {
    case chinese = "zh-Hans"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"
    case french = "fr"
    case german = "de"
    case russian = "ru"
    case spanish = "es"
    case italian = "it"

    var displayName: String {
        switch self {
        case .chinese:
            return "中文"
        case .english:
            return "英文"
        case .japanese:
            return "日文"
        case .korean:
            return "韩文"
        case .french:
            return "法文"
        case .german:
            return "德文"
        case .russian:
            return "俄文"
        case .spanish:
            return "西班牙文"
        case .italian:
            return "意大利文"
        }
    }

    var localeIdentifier: String {
        rawValue
    }

    var translationLanguage: Locale.Language {
        Locale.Language(identifier: localeIdentifier)
    }

    var speechLocaleIdentifier: String {
        switch self {
        case .chinese:
            return "zh-CN"
        case .english:
            return "en-US"
        case .japanese:
            return "ja-JP"
        case .korean:
            return "ko-KR"
        case .french:
            return "fr-FR"
        case .german:
            return "de-DE"
        case .russian:
            return "ru-RU"
        case .spanish:
            return "es-ES"
        case .italian:
            return "it-IT"
        }
    }

    var speechLocale: Locale {
        Locale(identifier: speechLocaleIdentifier)
    }

    static var defaultTarget: AppLanguage {
        .english
    }

    static func fromLanguageIdentifier(_ identifier: String) -> AppLanguage? {
        let normalized = identifier.lowercased()

        if normalized.hasPrefix("zh") {
            return .chinese
        }
        if normalized.hasPrefix("en") {
            return .english
        }
        if normalized.hasPrefix("ja") {
            return .japanese
        }
        if normalized.hasPrefix("ko") {
            return .korean
        }
        if normalized.hasPrefix("fr") {
            return .french
        }
        if normalized.hasPrefix("de") {
            return .german
        }
        if normalized.hasPrefix("ru") {
            return .russian
        }
        if normalized.hasPrefix("es") {
            return .spanish
        }
        if normalized.hasPrefix("it") {
            return .italian
        }

        return nil
    }

    static func systemPreferredLanguage() -> AppLanguage? {
        guard let preferred = Locale.preferredLanguages.first else {
            return nil
        }

        return fromLanguageIdentifier(preferred)
    }
}

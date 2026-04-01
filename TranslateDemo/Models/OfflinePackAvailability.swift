import Foundation

enum OfflinePackAvailability: String, Codable {
    case unknown
    case installed
    case downloadable
    case downloading
    case unsupported

    var displayName: String {
        switch self {
        case .unknown:
            return "未检查"
        case .installed:
            return "已安装"
        case .downloadable:
            return "可下载"
        case .downloading:
            return "下载中"
        case .unsupported:
            return "不支持"
        }
    }
}

struct LanguagePackSummary: Hashable {
    let language: AppLanguage
    let speechStatus: OfflinePackAvailability
    let translationStatus: OfflinePackAvailability

    var summaryText: String {
        "\(language.displayName) · 语音\(speechStatus.displayName) · 翻译\(translationStatus.displayName)"
    }
}

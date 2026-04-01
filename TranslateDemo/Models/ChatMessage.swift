import Foundation

enum MessageInputMode: String, Codable {
    case keyboard
    case voice

    var displayName: String {
        switch self {
        case .keyboard:
            return "键盘"
        case .voice:
            return "语音"
        }
    }
}

enum ChatMessageState: String, Codable {
    case detecting
    case transcribing
    case downloading
    case translating
    case completed
    case failed

    var displayTitle: String {
        switch self {
        case .detecting:
            return "识别语言中"
        case .transcribing:
            return "语音转写中"
        case .downloading:
            return "离线包下载中"
        case .translating:
            return "翻译中"
        case .completed:
            return "已完成"
        case .failed:
            return "失败"
        }
    }

    var isTerminal: Bool {
        switch self {
        case .completed, .failed:
            return true
        default:
            return false
        }
    }
}

struct ChatMessage: Identifiable, Codable, Equatable {
    let id: UUID
    var sourceText: String
    var translatedText: String
    var sourceLanguage: AppLanguage?
    var targetLanguage: AppLanguage
    var inputMode: MessageInputMode
    var createdAt: Date
    var state: ChatMessageState
    var errorMessage: String?
    var audioFileName: String?

    static func draftTextMessage(text: String, targetLanguage: AppLanguage) -> ChatMessage {
        ChatMessage(
            id: UUID(),
            sourceText: text,
            translatedText: "",
            sourceLanguage: nil,
            targetLanguage: targetLanguage,
            inputMode: .keyboard,
            createdAt: Date(),
            state: .detecting,
            errorMessage: nil,
            audioFileName: nil
        )
    }

    static func draftVoiceMessage(targetLanguage: AppLanguage) -> ChatMessage {
        ChatMessage(
            id: UUID(),
            sourceText: "正在处理语音输入…",
            translatedText: "",
            sourceLanguage: nil,
            targetLanguage: targetLanguage,
            inputMode: .voice,
            createdAt: Date(),
            state: .transcribing,
            errorMessage: nil,
            audioFileName: nil
        )
    }
}

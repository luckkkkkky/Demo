import Foundation

final class UITestOnlineTranslationService: OnlineTranslationServing {
    func runtimeStatus() -> OnlineTranslationRuntimeStatus {
        OnlineTranslationRuntimeStatus(
            providerName: "DeepSeek",
            modelName: "deepseek-chat",
            isAvailable: true,
            needsAPIKey: false,
            headline: "DeepSeek 在线翻译已就绪",
            detail: "UI Test stub service for online translation."
        )
    }

    func translate(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn]
    ) async throws -> String {
        if source == target {
            return text
        }

        if target == .english {
            return "DeepSeek translation: \(text)"
        }

        return "\(target.displayName)译文: \(text)"
    }
}

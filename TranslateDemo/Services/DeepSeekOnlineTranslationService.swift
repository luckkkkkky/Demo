import Foundation

protocol OnlineTranslationServing: AnyObject {
    func runtimeStatus() -> OnlineTranslationRuntimeStatus
    func translate(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn]
    ) async throws -> String
}

extension OnlineTranslationServing {
    func translate(text: String, source: AppLanguage, target: AppLanguage) async throws -> String {
        try await translate(text: text, source: source, target: target, context: [])
    }
}

enum OnlineTranslationError: LocalizedError {
    case sameLanguage
    case unsupportedLanguage(AppLanguage)
    case missingAPIKey
    case networkUnavailable
    case unauthorized
    case rateLimited
    case serviceError(String)
    case invalidResponse
    case emptyTranslation

    var errorDescription: String? {
        switch self {
        case .sameLanguage:
            return "源语言和目标语言相同，请切换目标语言后再试。"
        case let .unsupportedLanguage(language):
            return "\(language.displayName) 当前不在 DeepSeek 在线翻译支持范围内。"
        case .missingAPIKey:
            return "DeepSeek API Key 还没有配置，当前无法使用在线翻译。"
        case .networkUnavailable:
            return "当前网络不可用，无法连接 DeepSeek 在线翻译服务。"
        case .unauthorized:
            return "DeepSeek API Key 无效或已失效，请更新后再试。"
        case .rateLimited:
            return "DeepSeek 请求过于频繁，请稍后再试。"
        case let .serviceError(message):
            return message.isEmpty ? "DeepSeek 在线翻译服务暂时不可用。" : "DeepSeek 在线翻译返回错误：\(message)"
        case .invalidResponse:
            return "DeepSeek 在线翻译返回了无法识别的结果，请稍后再试。"
        case .emptyTranslation:
            return "DeepSeek 在线翻译没有返回有效译文，请换一种表达再试。"
        }
    }
}

final class DeepSeekConfigurationStore {
    private enum Keys {
        static let apiKey = "DeepSeekAPIKey"
        static let baseURL = "DeepSeekBaseURL"
        static let model = "DeepSeekModel"
    }

    private let defaults: UserDefaults
    private let bundle: Bundle
    private let processInfo: ProcessInfo

    init(
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main,
        processInfo: ProcessInfo = .processInfo
    ) {
        self.defaults = defaults
        self.bundle = bundle
        self.processInfo = processInfo
    }

    func apiKey() -> String? {
        if let envKey = nonEmptyValue(for: processInfo.environment["DEEPSEEK_API_KEY"]) {
            return envKey
        }

        if let storedKey = nonEmptyValue(for: defaults.string(forKey: Keys.apiKey)) {
            return storedKey
        }

        if let bundledKey = nonEmptyValue(for: bundle.object(forInfoDictionaryKey: Keys.apiKey) as? String) {
            return bundledKey
        }

        return nil
    }

    func baseURL() -> URL {
        if let envURLString = nonEmptyValue(for: processInfo.environment["DEEPSEEK_BASE_URL"]),
           let envURL = URL(string: envURLString) {
            return envURL
        }

        if let storedURLString = nonEmptyValue(for: defaults.string(forKey: Keys.baseURL)),
           let storedURL = URL(string: storedURLString) {
            return storedURL
        }

        if let bundledURLString = nonEmptyValue(for: bundle.object(forInfoDictionaryKey: Keys.baseURL) as? String),
           let bundledURL = URL(string: bundledURLString) {
            return bundledURL
        }

        return URL(string: "https://api.deepseek.com")!
    }

    func modelName() -> String {
        if let envModel = nonEmptyValue(for: processInfo.environment["DEEPSEEK_MODEL"]) {
            return envModel
        }

        if let storedModel = nonEmptyValue(for: defaults.string(forKey: Keys.model)) {
            return storedModel
        }

        if let bundledModel = nonEmptyValue(for: bundle.object(forInfoDictionaryKey: Keys.model) as? String) {
            return bundledModel
        }

        return "deepseek-chat"
    }

    func saveAPIKey(_ apiKey: String?) {
        defaults.set(nonEmptyValue(for: apiKey), forKey: Keys.apiKey)
    }

    private func nonEmptyValue(for string: String?) -> String? {
        guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

final class DeepSeekOnlineTranslationService: OnlineTranslationServing {
    private let configurationStore: DeepSeekConfigurationStore
    private let urlSession: URLSession
    private let supportedLanguages = Set(AppLanguage.allCases)
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init(
        configurationStore: DeepSeekConfigurationStore,
        urlSession: URLSession = .shared
    ) {
        self.configurationStore = configurationStore
        self.urlSession = urlSession
    }

    func runtimeStatus() -> OnlineTranslationRuntimeStatus {
        let modelName = configurationStore.modelName()
        guard configurationStore.apiKey() != nil else {
            return OnlineTranslationRuntimeStatus(
                providerName: "DeepSeek",
                modelName: modelName,
                isAvailable: false,
                needsAPIKey: true,
                headline: "等待配置 DeepSeek API Key",
                detail: "在线翻译页已经接入 DeepSeek，但当前调试包里还没有可用的 API Key。配置完成后即可通过网络调用 DeepSeek 在线翻译。"
            )
        }

        return OnlineTranslationRuntimeStatus(
            providerName: "DeepSeek",
            modelName: modelName,
            isAvailable: true,
            needsAPIKey: false,
            headline: "DeepSeek 在线翻译已就绪",
            detail: "当前使用 \(modelName)。应用会先在设备端识别源语言，再把文本发送给 DeepSeek 在线翻译并返回译文。"
        )
    }

    func translate(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn]
    ) async throws -> String {
        guard source != target else {
            throw OnlineTranslationError.sameLanguage
        }
        guard supportedLanguages.contains(source) else {
            throw OnlineTranslationError.unsupportedLanguage(source)
        }
        guard supportedLanguages.contains(target) else {
            throw OnlineTranslationError.unsupportedLanguage(target)
        }
        guard let apiKey = configurationStore.apiKey() else {
            throw OnlineTranslationError.missingAPIKey
        }

        var endpoint = configurationStore.baseURL()
        endpoint.append(path: "chat/completions")

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let payload = DeepSeekChatCompletionsRequest(
            model: configurationStore.modelName(),
            messages: makeMessages(text: text, source: source, target: target, context: context),
            temperature: 0,
            maxTokens: maxTokens(for: text)
        )
        request.httpBody = try encoder.encode(payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .internationalRoamingOff, .cannotFindHost, .cannotConnectToHost:
                throw OnlineTranslationError.networkUnavailable
            default:
                throw OnlineTranslationError.serviceError(error.localizedDescription)
            }
        } catch {
            throw OnlineTranslationError.serviceError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw OnlineTranslationError.invalidResponse
        }

        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            let envelope = try? decoder.decode(DeepSeekErrorEnvelope.self, from: data)

            switch httpResponse.statusCode {
            case 401, 403:
                throw OnlineTranslationError.unauthorized
            case 429:
                throw OnlineTranslationError.rateLimited
            default:
                throw OnlineTranslationError.serviceError(envelope?.error.message ?? "")
            }
        }

        let completion = try decoder.decode(DeepSeekChatCompletionsResponse.self, from: data)
        let content = completion.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let translatedText = sanitize(content)

        guard !translatedText.isEmpty else {
            throw OnlineTranslationError.emptyTranslation
        }

        return translatedText
    }

    private func makeMessages(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn]
    ) -> [DeepSeekChatMessage] {
        let contextBlock: String
        if context.isEmpty {
            contextBlock = "No prior translated conversation context."
        } else {
            contextBlock = context.enumerated().map { index, turn in
                """
                [\(index + 1)]
                source (\(turn.sourceLanguage.deepSeekPromptLanguageName)): \(turn.sourceText)
                translation (\(turn.targetLanguage.deepSeekPromptLanguageName)): \(turn.translatedText)
                """
            }
            .joined(separator: "\n\n")
        }

        return [
            DeepSeekChatMessage(
                role: "system",
                content: """
                You are a professional translation engine.
                Translate the user's text into the requested target language.
                Preserve tone, register, and formatting when reasonable.
                Use up to the last 3 translated turns only as context for wording consistency.
                Output only the final translated text.
                Do not add explanations, notes, quotation marks, labels, or the original text.
                """
            ),
            DeepSeekChatMessage(
                role: "user",
                content: """
                Prior translated conversation context:
                \(contextBlock)

                Source language: \(source.deepSeekPromptLanguageName)
                Target language: \(target.deepSeekPromptLanguageName)
                Latest text to translate:
                \(text)
                """
            )
        ]
    }

    private func maxTokens(for text: String) -> Int {
        min(512, max(48, Int(Double(text.count) * 4)))
    }

    private func sanitize(_ content: String) -> String {
        var normalized = content.trimmingCharacters(in: .whitespacesAndNewlines)

        if normalized.hasPrefix("```") {
            normalized = normalized
                .replacingOccurrences(of: "```text", with: "")
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        for marker in ["Translation:", "translation:", "译文：", "译文:", "输出：", "Output:"] {
            if normalized.hasPrefix(marker) {
                normalized = String(normalized.dropFirst(marker.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return normalized.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
    }
}

private struct DeepSeekChatCompletionsRequest: Encodable {
    let model: String
    let messages: [DeepSeekChatMessage]
    let temperature: Double
    let maxTokens: Int

    private enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case maxTokens = "max_tokens"
    }
}

private struct DeepSeekChatMessage: Codable {
    let role: String
    let content: String
}

private struct DeepSeekChatCompletionsResponse: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let message: DeepSeekChatMessage
    }
}

private struct DeepSeekErrorEnvelope: Decodable {
    let error: DeepSeekAPIError
}

private struct DeepSeekAPIError: Decodable {
    let message: String
}

private extension AppLanguage {
    var deepSeekPromptLanguageName: String {
        switch self {
        case .chinese:
            return "Chinese"
        case .english:
            return "English"
        case .japanese:
            return "Japanese"
        case .korean:
            return "Korean"
        case .french:
            return "French"
        case .german:
            return "German"
        case .russian:
            return "Russian"
        case .spanish:
            return "Spanish"
        case .italian:
            return "Italian"
        }
    }
}

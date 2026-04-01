import Foundation

protocol AITranslationServing: AnyObject {
    func runtimeStatus() -> AITranslationRuntimeStatus
    func prepareRecommendedModelIfNeeded() async throws
    func translate(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn]
    ) async throws -> String
}

extension AITranslationServing {
    func translate(text: String, source: AppLanguage, target: AppLanguage) async throws -> String {
        try await translate(text: text, source: source, target: target, context: [])
    }
}

enum AITranslationError: LocalizedError {
    case emptyText
    case sameLanguage
    case unsupportedLanguage(AppLanguage)
    case modelMissing(modelName: String)
    case runtimeUnavailable(runtimeName: String)
    case noNetworkForDownload
    case downloadTimedOut
    case invalidDownloadResponse
    case downloadFailed
    case generationFailed

    var errorDescription: String? {
        switch self {
        case .emptyText:
            return "请输入要翻译的内容。"
        case .sameLanguage:
            return "源语言和目标语言相同，请切换目标语言后再试。"
        case let .unsupportedLanguage(language):
            return "\(language.displayName) 当前不在 Qwen 离线翻译支持范围内。"
        case let .modelMissing(modelName):
            return "\(modelName) 还没有准备完成，请稍后再试。"
        case let .runtimeUnavailable(runtimeName):
            return "当前构建尚未接入 \(runtimeName) 本地推理引擎，请先使用“本地翻译”或“在线翻译”。"
        case .noNetworkForDownload:
            return "当前安装包里没有预置 Qwen 离线模型，且网络不可用，无法自动准备。请联网下载一次后再离线使用。"
        case .downloadTimedOut:
            return "Qwen 离线模型自动准备超时，请保持网络稳定后重试。"
        case .invalidDownloadResponse:
            return "Qwen 离线模型自动准备失败，服务器返回了异常响应。"
        case .downloadFailed:
            return "Qwen 离线模型自动准备失败，请稍后重试。"
        case .generationFailed:
            return "Qwen 离线模型未能生成有效译文，请换一种表达再试。"
        }
    }
}

struct LocalAIModelDescriptor: Hashable {
    let id: String
    let providerName: String
    let displayName: String
    let fileName: String
    let alternateFileNames: [String]
    let quantization: String
    let estimatedSizeDescription: String
    let huggingFaceRepository: String
    let minimumExpectedBytes: Int64

    var downloadURLs: [URL] {
        let encodedPath = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        let repository = huggingFaceRepository.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? huggingFaceRepository
        let primary = URL(string: "https://huggingface.co/\(repository)/resolve/main/\(encodedPath)?download=1")!
        let mirror = URL(string: "https://hf-mirror.com/\(repository)/resolve/main/\(encodedPath)")!
        return [primary, mirror]
    }

    var downloadURL: URL {
        downloadURLs[0]
    }

    var fullDisplayName: String {
        "\(displayName) · \(quantization)"
    }

    var allFileNames: [String] {
        [fileName] + alternateFileNames
    }
}

enum QwenLocalModels {
    static let recommended = LocalAIModelDescriptor(
        id: "qwen2_5_0_5b_instruct_q4_k_m",
        providerName: "Qwen",
        displayName: "Qwen2.5-0.5B-Instruct",
        fileName: "qwen2.5-0.5b-instruct-q4_k_m.gguf",
        alternateFileNames: ["Qwen2.5-0.5B-Instruct-Q4_K_M.gguf"],
        quantization: "Q4_K_M",
        estimatedSizeDescription: "约 0.4 GB",
        huggingFaceRepository: "Qwen/Qwen2.5-0.5B-Instruct-GGUF",
        minimumExpectedBytes: 480_000_000
    )
}

final class LocalAIModelStore {
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let urlSession: URLSession
    private let bundle: Bundle
    private let modelsDirectoryURL: URL
    private let validateModelFileSize: Bool

    init(
        defaults: UserDefaults,
        fileManager: FileManager = .default,
        urlSession: URLSession = .shared,
        bundle: Bundle = .main,
        baseDirectoryURL: URL? = nil,
        validateModelFileSize: Bool = true
    ) {
        self.defaults = defaults
        self.fileManager = fileManager
        self.urlSession = urlSession
        self.bundle = bundle
        self.validateModelFileSize = validateModelFileSize

        if let baseDirectoryURL {
            modelsDirectoryURL = baseDirectoryURL
        } else {
            let applicationSupportURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            modelsDirectoryURL = applicationSupportURL
                .appendingPathComponent("TranslateDemoAI", isDirectory: true)
                .appendingPathComponent("Models", isDirectory: true)
        }
    }

    func installedModelURL(for descriptor: LocalAIModelDescriptor) -> URL? {
        for fileName in descriptor.allFileNames {
            let candidate = modelsDirectoryURL.appendingPathComponent(fileName)
            if fileManager.fileExists(atPath: candidate.path), isValidModelFile(candidate, descriptor: descriptor) {
                if fileName == descriptor.fileName {
                    return candidate
                }

                let canonicalURL = modelsDirectoryURL.appendingPathComponent(descriptor.fileName)
                if fileManager.fileExists(atPath: canonicalURL.path) {
                    return canonicalURL
                }

                do {
                    try fileManager.copyItem(at: candidate, to: canonicalURL)
                    return canonicalURL
                } catch {
                    return candidate
                }
            }
        }

        return nil
    }

    func prepareRecommendedModelIfNeeded() async throws -> URL {
        let descriptor = QwenLocalModels.recommended

        if let installed = installedModelURL(for: descriptor) {
            saveActiveModel(descriptor)
            return installed
        }

        try prepareModelsDirectory()

        if let bundledModelURL = bundledModelURL(for: descriptor) {
            let destinationURL = modelsDirectoryURL.appendingPathComponent(descriptor.fileName)
            if fileManager.fileExists(atPath: destinationURL.path) {
                try? fileManager.removeItem(at: destinationURL)
            }
            try fileManager.copyItem(at: bundledModelURL, to: destinationURL)
            saveActiveModel(descriptor)
            return destinationURL
        }

        var lastDownloadError: AITranslationError?

        for downloadURL in descriptor.downloadURLs {
            do {
                let (temporaryURL, response) = try await urlSession.download(from: downloadURL)
                guard let httpResponse = response as? HTTPURLResponse, (200 ..< 300).contains(httpResponse.statusCode) else {
                    lastDownloadError = .invalidDownloadResponse
                    continue
                }

                let destinationURL = modelsDirectoryURL.appendingPathComponent(descriptor.fileName)
                if fileManager.fileExists(atPath: destinationURL.path) {
                    try? fileManager.removeItem(at: destinationURL)
                }
                try fileManager.moveItem(at: temporaryURL, to: destinationURL)

                saveActiveModel(descriptor)
                return destinationURL
            } catch let error as URLError {
                switch error.code {
                case .notConnectedToInternet, .networkConnectionLost, .internationalRoamingOff:
                    lastDownloadError = .noNetworkForDownload
                case .timedOut:
                    lastDownloadError = .downloadTimedOut
                default:
                    lastDownloadError = .downloadFailed
                }
            } catch {
                lastDownloadError = .downloadFailed
            }
        }

        throw lastDownloadError ?? .downloadFailed
    }

    func activeModel() -> LocalAIModelDescriptor {
        let storedID = defaults.string(forKey: Keys.activeModelID)
        if storedID == QwenLocalModels.recommended.id {
            return QwenLocalModels.recommended
        }
        return QwenLocalModels.recommended
    }

    private func saveActiveModel(_ descriptor: LocalAIModelDescriptor) {
        defaults.set(descriptor.id, forKey: Keys.activeModelID)
    }

    private func prepareModelsDirectory() throws {
        try fileManager.createDirectory(at: modelsDirectoryURL, withIntermediateDirectories: true)
    }

    private func bundledModelURL(for descriptor: LocalAIModelDescriptor) -> URL? {
        for fileName in descriptor.allFileNames {
            let directResource = bundle.url(forResource: fileName, withExtension: nil)
            if let directResource, fileManager.fileExists(atPath: directResource.path), isValidModelFile(directResource, descriptor: descriptor) {
                return directResource
            }

            let subdirectoryResource = bundle.url(
                forResource: fileName,
                withExtension: nil,
                subdirectory: "PrebuiltModels"
            )
            if let subdirectoryResource, fileManager.fileExists(atPath: subdirectoryResource.path), isValidModelFile(subdirectoryResource, descriptor: descriptor) {
                return subdirectoryResource
            }

            let fallbackResource = bundle.resourceURL?
                .appendingPathComponent("PrebuiltModels", isDirectory: true)
                .appendingPathComponent(fileName)
            if let fallbackResource, fileManager.fileExists(atPath: fallbackResource.path), isValidModelFile(fallbackResource, descriptor: descriptor) {
                return fallbackResource
            }
        }

        return nil
    }

    private func isValidModelFile(_ url: URL, descriptor: LocalAIModelDescriptor) -> Bool {
        if !validateModelFileSize {
            return true
        }

        guard
            let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
            let fileSize = values.fileSize
        else {
            return false
        }

        return Int64(fileSize) >= descriptor.minimumExpectedBytes
    }

    private enum Keys {
        static let activeModelID = "TranslateDemoAI.ActiveModelID"
    }
}

protocol LocalAITextGenerationRuntime: AnyObject {
    var runtimeName: String { get }
    var isRuntimeAvailable: Bool { get }
    var runtimeBuildNumber: Int? { get }
    func generate(
        prompt: String,
        modelURL: URL,
        maxNewTokens: Int,
        preferSingleLineOutput: Bool,
        applyChatTemplate: Bool
    ) async throws -> String
}

extension LocalAITextGenerationRuntime {
    var runtimeBuildNumber: Int? { nil }
}

@MainActor
final class QwenAITranslationService: AITranslationServing {
    private let modelStore: LocalAIModelStore
    private let runtime: LocalAITextGenerationRuntime
    private let supportedLanguages = Set(AppLanguage.allCases)

    init(modelStore: LocalAIModelStore, runtime: LocalAITextGenerationRuntime) {
        self.modelStore = modelStore
        self.runtime = runtime
    }

    func runtimeStatus() -> AITranslationRuntimeStatus {
        let model = modelStore.activeModel()
        let installedModelURL = modelStore.installedModelURL(for: model)

        if !runtime.isRuntimeAvailable {
            return AITranslationRuntimeStatus(
                modelName: "\(model.providerName) \(model.fullDisplayName)",
                isAvailable: false,
                isModelInstalled: installedModelURL != nil,
                needsModelPreparation: false,
                headline: "当前构建未集成本地 AI 推理引擎",
                detail: "AI 翻译页当前使用 Qwen 离线模型，但这次调试包还没有把 \(runtime.runtimeName) 打进去，所以只能查看状态，暂时不能执行本地 AI 翻译。"
            )
        }

        if installedModelURL != nil {
            return AITranslationRuntimeStatus(
                modelName: "\(model.providerName) \(model.fullDisplayName)",
                isAvailable: true,
                isModelInstalled: true,
                needsModelPreparation: false,
                headline: "Qwen 离线翻译模型已就绪",
                detail: "当前使用 \(model.fullDisplayName)。应用会优先导入随包预置模型；如果调试包里没有预置文件，仍然可以联网自动下载一次，随后离线使用。"
            )
        }

        return AITranslationRuntimeStatus(
            modelName: "\(model.providerName) \(model.fullDisplayName)",
            isAvailable: false,
            isModelInstalled: false,
            needsModelPreparation: true,
            headline: "正在等待准备 Qwen 离线模型",
            detail: "应用会先尝试导入随包预置的 \(model.fullDisplayName)，找不到时再自动下载。准备完成后即可纯离线使用。"
        )
    }

    func prepareRecommendedModelIfNeeded() async throws {
        _ = try await modelStore.prepareRecommendedModelIfNeeded()
    }

    func translate(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn]
    ) async throws -> String {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw AITranslationError.emptyText
        }
        guard source != target else {
            throw AITranslationError.sameLanguage
        }
        guard supportedLanguages.contains(source) else {
            throw AITranslationError.unsupportedLanguage(source)
        }
        guard supportedLanguages.contains(target) else {
            throw AITranslationError.unsupportedLanguage(target)
        }

        let model = modelStore.activeModel()
        guard let modelURL = modelStore.installedModelURL(for: model) else {
            throw AITranslationError.modelMissing(modelName: model.fullDisplayName)
        }
        guard runtime.isRuntimeAvailable else {
            throw AITranslationError.runtimeUnavailable(runtimeName: runtime.runtimeName)
        }

        let profile = generationProfile(for: normalized)
        for candidate in promptCandidates(
            text: normalized,
            source: source,
            target: target,
            context: Array(context.suffix(3)),
            profile: profile
        ) {
            let rawOutput = try await runtime.generate(
                prompt: candidate.prompt,
                modelURL: modelURL,
                maxNewTokens: candidate.maxNewTokens,
                preferSingleLineOutput: candidate.prefersSingleLineOutput,
                applyChatTemplate: candidate.applyChatTemplate
            )

            let translated = sanitize(
                rawOutput,
                target: target,
                prefersSingleLineOutput: candidate.prefersSingleLineOutput
            )

            if isAcceptableTranslation(
                translated,
                sourceText: normalized,
                source: source,
                target: target,
                prefersSingleLineOutput: candidate.prefersSingleLineOutput
            ) {
                return translated
            }
        }

        throw AITranslationError.generationFailed
    }

    private func promptCandidates(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn],
        profile: AITranslationGenerationProfile
    ) -> [AIPromptCandidate] {
        let contextSection = makeContextSection(from: context)
        let englishPrompt = """
        You are a precise translation engine.
        Translate the final input from \(source.promptLanguageName) to \(target.promptLanguageName).
        Use the recent translated turns only to keep terminology and tone consistent.
        If the final input is a fragment, title, short phrase, or sentence fragment, translate it as a fragment. Do not force it into a full reply.
        Do not answer the user's question. Do not explain. Do not continue the conversation. Do not repeat the source text.
        Output only the translation wrapped in <translation> and </translation>.

        \(contextSection)

        Final source text:
        \(text)
        """

        let chinesePrompt = """
        你是专业翻译引擎。
        请把最后一段\(source.promptLanguageNameChinese)翻译成\(target.promptLanguageNameChinese)。
        最近三轮上下文只用于保持术语和语气一致，不要把上下文重新翻译出来。
        如果最后输入是词语、短语、标题或残句，也按原形态翻译，不要硬凑成完整回答。
        不要解释，不要扩写，不要继续对话，不要重复原文。
        只输出 <translation>译文</translation>。

        \(contextSection)

        最后一段原文：
        \(text)
        """

        let strictFallbackPrompt = """
        Translate only the final text from \(source.promptLanguageName) to \(target.promptLanguageName).
        Return one translation only.
        No explanation.
        No labels.
        No source text.
        Wrap the translation with <translation> and </translation>.

        \(text)
        """

        let compactRawPrompt = """
        Translate the following \(source.promptLanguageName) text into \(target.promptLanguageName).
        Output only the translation itself.
        \(text)
        """

        if source == .chinese || target == .chinese {
            var candidates = [
                AIPromptCandidate(
                    prompt: chinesePrompt,
                    maxNewTokens: profile.maxNewTokens,
                    prefersSingleLineOutput: profile.prefersSingleLineOutput,
                    applyChatTemplate: true
                ),
                AIPromptCandidate(
                    prompt: englishPrompt,
                    maxNewTokens: max(profile.maxNewTokens, 40),
                    prefersSingleLineOutput: profile.prefersSingleLineOutput,
                    applyChatTemplate: true
                ),
                AIPromptCandidate(
                    prompt: strictFallbackPrompt,
                    maxNewTokens: max(min(profile.maxNewTokens, 72), 24),
                    prefersSingleLineOutput: true,
                    applyChatTemplate: true
                )
            ]

            if profile.prefersSingleLineOutput {
                candidates.append(
                    AIPromptCandidate(
                        prompt: compactRawPrompt,
                        maxNewTokens: max(min(profile.maxNewTokens, 32), 16),
                        prefersSingleLineOutput: true,
                        applyChatTemplate: false
                    )
                )
            }

            return candidates
        }

        var candidates = [
            AIPromptCandidate(
                prompt: englishPrompt,
                maxNewTokens: profile.maxNewTokens,
                prefersSingleLineOutput: profile.prefersSingleLineOutput,
                applyChatTemplate: true
            ),
            AIPromptCandidate(
                prompt: strictFallbackPrompt,
                maxNewTokens: max(min(profile.maxNewTokens, 72), 24),
                prefersSingleLineOutput: true,
                applyChatTemplate: true
            )
        ]

        if profile.prefersSingleLineOutput {
            candidates.append(
                AIPromptCandidate(
                    prompt: compactRawPrompt,
                    maxNewTokens: max(min(profile.maxNewTokens, 32), 16),
                    prefersSingleLineOutput: true,
                    applyChatTemplate: false
                )
            )
        }

        return candidates
    }

    private func generationProfile(for text: String) -> AITranslationGenerationProfile {
        let compact = !text.contains("\n")
        let length = text.trimmingCharacters(in: .whitespacesAndNewlines).count

        if compact, length <= 4 {
            return AITranslationGenerationProfile(maxNewTokens: 24, prefersSingleLineOutput: true)
        }
        if compact, length <= 12 {
            return AITranslationGenerationProfile(maxNewTokens: 40, prefersSingleLineOutput: true)
        }
        if compact, length <= 40 {
            return AITranslationGenerationProfile(maxNewTokens: 96, prefersSingleLineOutput: true)
        }
        if compact, length <= 120 {
            return AITranslationGenerationProfile(maxNewTokens: 160, prefersSingleLineOutput: true)
        }

        return AITranslationGenerationProfile(
            maxNewTokens: min(320, max(192, Int(Double(length) * 2.2))),
            prefersSingleLineOutput: false
        )
    }

    private func makeContextSection(from context: [TranslationContextTurn]) -> String {
        guard !context.isEmpty else {
            return "Recent translated turns: none."
        }

        let turns = context.enumerated().map { index, turn in
            """
            Turn \(index + 1):
            - Source (\(turn.sourceLanguage.promptLanguageName)): \(turn.sourceText)
            - Translation (\(turn.targetLanguage.promptLanguageName)): \(turn.translatedText)
            """
        }

        return """
        Recent translated turns:
        \(turns.joined(separator: "\n"))
        """
    }

    private func sanitize(
        _ text: String,
        target: AppLanguage,
        prefersSingleLineOutput: Bool
    ) -> String {
        var normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if let tagged = extractTaggedTranslation(from: normalized) {
            normalized = tagged
        }

        for marker in [
            "Translation:",
            "translation:",
            "译文：",
            "译文:",
            "Output:",
            "输出：",
            "<|im_end|>",
            "<|im_start|>assistant",
            "assistant",
            "Final translation:"
        ] {
            normalized = normalized.replacingOccurrences(of: marker, with: "")
        }

        let cleanedLines = candidateSegments(from: normalized)

        if prefersSingleLineOutput {
            let preferredLine = cleanedLines
                .max(by: { score($0, for: target) < score($1, for: target) })
                ?? cleanedLines.first
            return preferredLine ?? normalized
        }

        let matchingLines = cleanedLines.filter { target.scriptConfidence(in: $0) >= 0.25 }
        let merged = (matchingLines.isEmpty ? cleanedLines : matchingLines).joined(separator: "\n")
        return merged.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractTaggedTranslation(from text: String) -> String? {
        guard let openingRange = text.range(of: "<translation>", options: .caseInsensitive),
              let closingRange = text.range(of: "</translation>", options: .caseInsensitive),
              openingRange.upperBound <= closingRange.lowerBound
        else {
            return nil
        }

        return String(text[openingRange.upperBound ..< closingRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isAcceptableTranslation(
        _ text: String,
        sourceText: String,
        source: AppLanguage,
        target: AppLanguage,
        prefersSingleLineOutput: Bool
    ) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            return false
        }

        if equivalentText(normalized) == equivalentText(sourceText) {
            return false
        }

        let targetConfidence = target.scriptConfidence(in: normalized)
        let sourceConfidence = source.scriptConfidence(in: normalized)
        let sourceSpecificCharacterCount = sourceSpecificCharacterCount(in: normalized, language: source)
        let sourceLength = sourceText.trimmingCharacters(in: .whitespacesAndNewlines).count

        if target.isLatinAlphabetLanguage {
            let letterCount = normalized.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            guard letterCount > 0 else {
                return false
            }
            let minimumConfidence = sourceLength <= 8 ? 0.18 : 0.22
            guard targetConfidence >= minimumConfidence else {
                return false
            }
            if source != target, sourceSpecificCharacterCount > 0 {
                return false
            }
            if source != target, sourceConfidence > 0.72 {
                return false
            }

            if prefersSingleLineOutput {
                let maxReasonableLength = max(80, sourceLength * 14)
                if normalized.count > maxReasonableLength {
                    return false
                }
            }
            return true
        }

        guard targetConfidence >= 0.28 else {
            return false
        }
        if source != target, sourceConfidence > 0.78 {
            return false
        }

        return true
    }

    private func sourceSpecificCharacterCount(in text: String, language: AppLanguage) -> Int {
        text.unicodeScalars.reduce(into: 0) { partialResult, scalar in
            guard !scalar.properties.isWhitespace else {
                return
            }

            if language.acceptsAsSourceSpecificScript(scalar) {
                partialResult += 1
            }
        }
    }

    private func equivalentText(_ text: String) -> String {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private func candidateSegments(from text: String) -> [String] {
        var candidates: [String] = []

        func append(_ candidate: String) {
            let cleaned = candidate
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'`[](){}<>"))
            guard !cleaned.isEmpty else {
                return
            }
            if !candidates.contains(cleaned) {
                candidates.append(cleaned)
            }
        }

        append(text)

        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for line in lines {
            append(line)

            for separator in ["：", ":", "->", "=>", "译成", "translation", "Translation"] {
                if let range = line.range(of: separator, options: .caseInsensitive) {
                    append(String(line[range.upperBound...]))
                }
            }
        }

        for quoted in quotedSegments(in: text) {
            append(quoted)
        }

        return candidates
    }

    private func quotedSegments(in text: String) -> [String] {
        let patterns = [
            "\"([^\"]{1,160})\"",
            "“([^”]{1,160})”",
            "'([^']{1,160})'",
            "`([^`]{1,160})`"
        ]

        var segments: [String] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else {
                continue
            }

            let matches = regex.matches(
                in: text,
                range: NSRange(text.startIndex ..< text.endIndex, in: text)
            )
            for match in matches {
                guard match.numberOfRanges > 1,
                      let range = Range(match.range(at: 1), in: text)
                else {
                    continue
                }
                segments.append(String(text[range]))
            }
        }

        return segments
    }

    private func score(_ text: String, for target: AppLanguage) -> Double {
        let targetConfidence = target.scriptConfidence(in: text)
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let nonWhitespace = text.unicodeScalars.filter { !$0.properties.isWhitespace }.count
        let density = nonWhitespace == 0 ? 0 : Double(letters) / Double(nonWhitespace)
        return (targetConfidence * 1000) + (density * 100) + Double(min(letters, 80))
    }
}

private struct AITranslationGenerationProfile {
    let maxNewTokens: Int
    let prefersSingleLineOutput: Bool
}

private struct AIPromptCandidate {
    let prompt: String
    let maxNewTokens: Int
    let prefersSingleLineOutput: Bool
    let applyChatTemplate: Bool
}

private extension AppLanguage {
    func acceptsAsSourceSpecificScript(_ scalar: UnicodeScalar) -> Bool {
        switch self {
        case .chinese:
            return scalar.value >= 0x4E00 && scalar.value <= 0x9FFF
        case .japanese:
            return (scalar.value >= 0x3040 && scalar.value <= 0x30FF)
                || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF)
        case .korean:
            return scalar.value >= 0xAC00 && scalar.value <= 0xD7AF
        case .russian:
            return scalar.value >= 0x0400 && scalar.value <= 0x04FF
        case .english, .french, .german, .spanish, .italian:
            return false
        }
    }

    var promptLanguageName: String {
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

    var promptLanguageNameChinese: String {
        switch self {
        case .chinese:
            return "中文"
        case .english:
            return "英语"
        case .japanese:
            return "日语"
        case .korean:
            return "韩语"
        case .french:
            return "法语"
        case .german:
            return "德语"
        case .russian:
            return "俄语"
        case .spanish:
            return "西班牙语"
        case .italian:
            return "意大利语"
        }
    }

    var isLatinAlphabetLanguage: Bool {
        switch self {
        case .english, .french, .german, .spanish, .italian:
            return true
        case .chinese, .japanese, .korean, .russian:
            return false
        }
    }

    func accepts(_ scalar: UnicodeScalar) -> Bool {
        switch self {
        case .chinese:
            return scalar.value >= 0x4E00 && scalar.value <= 0x9FFF
        case .japanese:
            return (scalar.value >= 0x3040 && scalar.value <= 0x30FF)
                || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF)
        case .korean:
            return scalar.value >= 0xAC00 && scalar.value <= 0xD7AF
        case .russian:
            return scalar.value >= 0x0400 && scalar.value <= 0x04FF
        case .english, .french, .german, .spanish, .italian:
            return CharacterSet.letters.contains(scalar)
                && (
                    (scalar.value >= 0x0041 && scalar.value <= 0x024F)
                    || (scalar.value >= 0x1E00 && scalar.value <= 0x1EFF)
                )
        }
    }

    func scriptConfidence(in text: String) -> Double {
        let characters = Array(text.unicodeScalars).filter { !$0.properties.isWhitespace }
        guard !characters.isEmpty else {
            return 0
        }

        let matched = characters.filter { accepts($0) }
        return Double(matched.count) / Double(characters.count)
    }
}

import Foundation

@MainActor
final class UITestAITranslationService: AITranslationServing {
    private let scenario: UITestScenario
    private var downloadedModel: Bool

    init(scenario: UITestScenario) {
        self.scenario = scenario

        switch scenario {
        case .aiTranslationSuccess, .aiTranslationFailure:
            downloadedModel = true
        case .aiModelMissing, .aiDownloadFailure, .aiRuntimeUnavailable:
            downloadedModel = false
        }
    }

    func runtimeStatus() -> AITranslationRuntimeStatus {
        switch scenario {
        case .aiRuntimeUnavailable:
            return AITranslationRuntimeStatus(
                modelName: "Qwen Qwen2.5-0.5B-Instruct · Q4_K_M",
                isAvailable: false,
                isModelInstalled: downloadedModel,
                needsModelPreparation: false,
                headline: "当前构建未集成本地 AI 推理引擎",
                detail: "UI Test 场景：模拟真机构建缺少 llama.cpp 运行时，AI 翻译页应给出明确限制提示。"
            )
        case .aiModelMissing, .aiDownloadFailure:
            if downloadedModel {
                return readyStatus(detail: "UI Test 场景：模型已准备完成，可直接进行离线 AI 翻译。")
            }
            return AITranslationRuntimeStatus(
                modelName: "Qwen Qwen2.5-0.5B-Instruct · Q4_K_M",
                isAvailable: false,
                isModelInstalled: false,
                needsModelPreparation: true,
                headline: "正在等待准备 Qwen 离线模型",
                detail: "UI Test 场景：应用会自动准备模型，准备完成后即可离线 AI 翻译。"
            )
        case .aiTranslationSuccess:
            return readyStatus(detail: "UI Test 场景：模型和运行时都已准备完成。")
        case .aiTranslationFailure:
            return readyStatus(detail: "UI Test 场景：模型已就绪，但翻译调用会返回失败。")
        }
    }

    func prepareRecommendedModelIfNeeded() async throws {
        switch scenario {
        case .aiDownloadFailure:
            throw AITranslationError.noNetworkForDownload
        case .aiRuntimeUnavailable:
            throw AITranslationError.runtimeUnavailable(runtimeName: "llama.cpp")
        case .aiModelMissing, .aiTranslationSuccess, .aiTranslationFailure:
            downloadedModel = true
        }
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

        switch scenario {
        case .aiRuntimeUnavailable:
            throw AITranslationError.runtimeUnavailable(runtimeName: "llama.cpp")
        case .aiDownloadFailure, .aiModelMissing:
            guard downloadedModel else {
                throw AITranslationError.modelMissing(modelName: "Qwen2.5-0.5B-Instruct · Q4_K_M")
            }
            return "Hello from UI Test"
        case .aiTranslationFailure:
            throw AITranslationError.generationFailed
        case .aiTranslationSuccess:
            return translationResult(for: normalized, target: target)
        }
    }

    private func readyStatus(detail: String) -> AITranslationRuntimeStatus {
        AITranslationRuntimeStatus(
            modelName: "Qwen Qwen2.5-0.5B-Instruct · Q4_K_M",
            isAvailable: true,
            isModelInstalled: true,
            needsModelPreparation: false,
            headline: "Qwen 离线翻译模型已就绪",
            detail: detail
        )
    }

    private func translationResult(for text: String, target: AppLanguage) -> String {
        if target == .english {
            return "Hello from UI Test"
        }
        return "[\(target.displayName)] \(text)"
    }
}

final class UITestSpeechTranscriptionService: SpeechTranscribing {
    var isRecording = false

    func requestMicrophonePermission() async -> Bool {
        true
    }

    func startRecording() throws {
        isRecording = true
    }

    func stopRecordingAndTranscribe(
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> SpeechTranscriptResult {
        isRecording = false
        return SpeechTranscriptResult(
            text: "你好",
            language: preferredSourceLanguage ?? .chinese,
            audioFileName: "ui-test.m4a"
        )
    }

    func transcribeSavedAudio(
        named fileName: String,
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> SpeechTranscriptResult {
        SpeechTranscriptResult(
            text: "你好",
            language: preferredSourceLanguage ?? .chinese,
            audioFileName: fileName
        )
    }

    func speechPackStatus(for language: AppLanguage) async -> OfflinePackAvailability {
        .installed
    }

    func ensureSpeechPack(for language: AppLanguage) async throws {}
}

final class UITestLanguageDetectionService: LanguageDetecting {
    func detectLanguage(for text: String) -> AppLanguage? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            return nil
        }
        return .chinese
    }

    func confidence(for text: String, matching language: AppLanguage) -> Double {
        detectLanguage(for: text) == language ? 0.99 : 0.01
    }
}

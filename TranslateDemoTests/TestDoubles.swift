import Foundation
@testable import TranslateDemo

struct LanguagePair: Hashable {
    let source: AppLanguage
    let target: AppLanguage
}

enum MockFailure: LocalizedError {
    case expected(String)

    var errorDescription: String? {
        switch self {
        case let .expected(message):
            return message
        }
    }
}

final class MockLanguageDetector: LanguageDetecting {
    var detectedLanguage: AppLanguage?
    var detectHandler: ((String) -> AppLanguage?)?
    var confidenceValues: [AppLanguage: Double] = [:]

    func detectLanguage(for text: String) -> AppLanguage? {
        if let detectHandler {
            return detectHandler(text)
        }
        return detectedLanguage
    }

    func confidence(for text: String, matching language: AppLanguage) -> Double {
        confidenceValues[language] ?? 0
    }
}

final class MockTranslationService: TranslationServing {
    struct TranslateCall: Equatable {
        let text: String
        let source: AppLanguage
        let target: AppLanguage
    }

    var packStatuses: [LanguagePair: OfflinePackAvailability] = [:]
    var translateResult: Result<String, Error> = .success("translated")
    var prefetchResult: Result<Void, Error> = .success(())
    var prefetchHandler: ((AppLanguage, AppLanguage) async throws -> Void)?
    var translateHandler: ((String, AppLanguage, AppLanguage) async throws -> String)?
    private(set) var prefetchCalls: [LanguagePair] = []
    private(set) var translateCalls: [TranslateCall] = []
    private(set) var cancelCallCount = 0

    func packStatus(source: AppLanguage, target: AppLanguage) async -> OfflinePackAvailability {
        packStatuses[LanguagePair(source: source, target: target)] ?? .installed
    }

    func prefetchTranslation(source: AppLanguage, target: AppLanguage) async throws {
        prefetchCalls.append(LanguagePair(source: source, target: target))
        if let prefetchHandler {
            try await prefetchHandler(source, target)
            return
        }
        try prefetchResult.get()
    }

    func translate(text: String, source: AppLanguage, target: AppLanguage) async throws -> String {
        translateCalls.append(TranslateCall(text: text, source: source, target: target))
        if let translateHandler {
            return try await translateHandler(text, source, target)
        }
        return try translateResult.get()
    }

    func cancelPendingOperations() {
        cancelCallCount += 1
    }
}

final class MockSpeechService: SpeechTranscribing {
    var isRecording = false
    var microphonePermissionGranted = true
    var startRecordingError: Error?
    var stopRecordingResult: Result<SpeechTranscriptResult, Error> = .failure(MockFailure.expected("Missing stop result"))
    var transcribeSavedAudioResult: Result<SpeechTranscriptResult, Error> = .failure(MockFailure.expected("Missing saved result"))
    var speechStatuses: [AppLanguage: OfflinePackAvailability] = [:]
    var ensureSpeechPackResult: Result<Void, Error> = .success(())
    var ensureSpeechPackHandler: ((AppLanguage) async throws -> Void)?

    private(set) var startRecordingCallCount = 0
    private(set) var stopRecordingCallCount = 0
    private(set) var ensureSpeechPackCalls: [AppLanguage] = []
    private(set) var transcribeSavedAudioCalls: [(fileName: String, targetLanguage: AppLanguage, preferredSourceLanguage: AppLanguage?)] = []

    func requestMicrophonePermission() async -> Bool {
        microphonePermissionGranted
    }

    func startRecording() throws {
        startRecordingCallCount += 1
        if let startRecordingError {
            throw startRecordingError
        }
        isRecording = true
    }

    func stopRecordingAndTranscribe(
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> SpeechTranscriptResult {
        stopRecordingCallCount += 1
        isRecording = false
        return try stopRecordingResult.get()
    }

    func transcribeSavedAudio(
        named fileName: String,
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> SpeechTranscriptResult {
        transcribeSavedAudioCalls.append((fileName, targetLanguage, preferredSourceLanguage))
        return try transcribeSavedAudioResult.get()
    }

    func speechPackStatus(for language: AppLanguage) async -> OfflinePackAvailability {
        speechStatuses[language] ?? .installed
    }

    func ensureSpeechPack(for language: AppLanguage) async throws {
        ensureSpeechPackCalls.append(language)
        if let ensureSpeechPackHandler {
            try await ensureSpeechPackHandler(language)
            return
        }
        try ensureSpeechPackResult.get()
    }
}

final class MockOnlineTranslationService: OnlineTranslationServing {
    struct TranslateCall: Equatable {
        let text: String
        let source: AppLanguage
        let target: AppLanguage
        let context: [TranslationContextTurn]
    }

    var status = OnlineTranslationRuntimeStatus(
        providerName: "DeepSeek",
        modelName: "deepseek-chat",
        isAvailable: true,
        needsAPIKey: false,
        headline: "DeepSeek 在线翻译已就绪",
        detail: "Mock service is ready."
    )
    var translateResult: Result<String, Error> = .success("translated")
    private(set) var translateCalls: [TranslateCall] = []

    func runtimeStatus() -> OnlineTranslationRuntimeStatus {
        status
    }

    func translate(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn]
    ) async throws -> String {
        translateCalls.append(TranslateCall(text: text, source: source, target: target, context: context))
        return try translateResult.get()
    }
}

final class MockAITranslationService: AITranslationServing {
    struct TranslateCall: Equatable {
        let text: String
        let source: AppLanguage
        let target: AppLanguage
        let context: [TranslationContextTurn]
    }

    var status = AITranslationRuntimeStatus(
        modelName: "Qwen Qwen2.5-0.5B-Instruct · Q4_K_M",
        isAvailable: true,
        isModelInstalled: true,
        needsModelPreparation: false,
        headline: "Qwen 离线翻译模型已就绪",
        detail: "Mock AI service is ready."
    )
    var translateResult: Result<String, Error> = .success("translated")
    var prepareResult: Result<Void, Error> = .success(())
    var translateHandler: ((String, AppLanguage, AppLanguage, [TranslationContextTurn]) async throws -> String)?
    private(set) var translateCalls: [TranslateCall] = []
    private(set) var prepareCallCount = 0

    func runtimeStatus() -> AITranslationRuntimeStatus {
        status
    }

    func prepareRecommendedModelIfNeeded() async throws {
        prepareCallCount += 1
        try prepareResult.get()
    }

    func translate(
        text: String,
        source: AppLanguage,
        target: AppLanguage,
        context: [TranslationContextTurn]
    ) async throws -> String {
        translateCalls.append(TranslateCall(text: text, source: source, target: target, context: context))
        if let translateHandler {
            return try await translateHandler(text, source, target, context)
        }
        return try translateResult.get()
    }
}

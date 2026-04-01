import Foundation

struct OnlineTranslationViewState {
    let messages: [ChatMessage]
    let targetLanguage: AppLanguage
    let isRecording: Bool
    let isBusy: Bool
    let statusText: String
    let providerSummary: String
    let runtimeHeadline: String
    let runtimeDetail: String
    let canTranslate: Bool
    let needsAPIKey: Bool
}

@MainActor
final class OnlineTranslationViewModel {
    var onStateChange: ((OnlineTranslationViewState) -> Void)?
    var onUserMessage: ((String) -> Void)?

    private let store: ConversationStore
    private let detector: LanguageDetecting
    private let onlineTranslationService: OnlineTranslationServing
    private let speechService: SpeechTranscribing

    private var messages: [ChatMessage] = []
    private var targetLanguage: AppLanguage
    private var recentSourceLanguage: AppLanguage?
    private var isRecording = false
    private var isBusy = false
    private var runtimeStatus: OnlineTranslationRuntimeStatus

    init(
        store: ConversationStore,
        detector: LanguageDetecting,
        onlineTranslationService: OnlineTranslationServing,
        speechService: SpeechTranscribing
    ) {
        self.store = store
        self.detector = detector
        self.onlineTranslationService = onlineTranslationService
        self.speechService = speechService
        targetLanguage = store.loadTargetLanguage()
        recentSourceLanguage = store.loadRecentSourceLanguage()
        runtimeStatus = onlineTranslationService.runtimeStatus()
    }

    func load() {
        messages = store.loadMessages()
        refreshRuntimeStatus()
        publishState()
    }

    func selectTargetLanguage(_ language: AppLanguage) {
        targetLanguage = language
        store.saveTargetLanguage(language)
        refreshRuntimeStatus()
        publishState()
    }

    func sendText(_ rawText: String) {
        refreshRuntimeStatus()

        if let unavailableMessage = unavailableInteractionMessage() {
            onUserMessage?(unavailableMessage)
            publishState()
            return
        }

        let normalized = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            onUserMessage?("请输入要翻译的文字。")
            return
        }

        let message = ChatMessage.draftTextMessage(text: normalized, targetLanguage: targetLanguage)
        messages.append(message)
        persistMessages()
        publishState()

        Task {
            await processTextMessage(messageID: message.id, text: normalized)
        }
    }

    func toggleRecording() {
        refreshRuntimeStatus()

        if let unavailableMessage = unavailableInteractionMessage() {
            onUserMessage?(unavailableMessage)
            publishState()
            return
        }

        if isRecording {
            finishRecording()
        } else {
            startRecording()
        }
    }

    func retryMessage(id: UUID) {
        guard let message = messages.first(where: { $0.id == id }) else {
            return
        }

        switch message.inputMode {
        case .keyboard:
            updateMessage(id) {
                $0.state = .detecting
                $0.errorMessage = nil
                $0.translatedText = ""
            }
            Task {
                await processTextMessage(messageID: id, text: message.sourceText)
            }
        case .voice:
            guard let audioFileName = message.audioFileName else {
                onUserMessage?("这条语音消息缺少录音文件，请重新录音。")
                return
            }

            updateMessage(id) {
                $0.state = .transcribing
                $0.errorMessage = nil
                $0.translatedText = ""
                $0.sourceText = "正在重新处理语音输入…"
            }

            Task {
                await processVoiceMessage(messageID: id, audioFileName: audioFileName)
            }
        }
    }

    func showServiceInfo() -> OnlineTranslationRuntimeStatus {
        refreshRuntimeStatus()
        return runtimeStatus
    }

    private func startRecording() {
        isBusy = true
        publishState()

        Task {
            defer {
                isBusy = false
                publishState()
            }

            let granted = await speechService.requestMicrophonePermission()
            guard granted else {
                onUserMessage?(SpeechServiceError.microphonePermissionDenied.localizedDescription)
                return
            }

            do {
                try speechService.startRecording()
                isRecording = true
            } catch {
                onUserMessage?(error.localizedDescription)
            }

            publishState()
        }
    }

    private func finishRecording() {
        let message = ChatMessage.draftVoiceMessage(targetLanguage: targetLanguage)
        messages.append(message)
        persistMessages()

        isRecording = false
        isBusy = true
        publishState()

        Task {
            await processVoiceMessage(messageID: message.id, audioFileName: nil)
        }
    }

    private func processTextMessage(messageID: UUID, text: String) async {
        isBusy = true
        publishState()
        defer {
            isBusy = false
            publishState()
        }

        refreshRuntimeStatus()

        guard let detectedLanguage = detector.detectLanguage(for: text) else {
            failMessage(messageID, message: "未能识别这段文字的语言，请尝试换一种表达。")
            return
        }

        recentSourceLanguage = detectedLanguage
        store.saveRecentSourceLanguage(detectedLanguage)

        updateMessage(messageID) {
            $0.sourceLanguage = detectedLanguage
            $0.state = .translating
            $0.errorMessage = nil
        }

        do {
            let translatedText = try await onlineTranslationService.translate(
                text: text,
                source: detectedLanguage,
                target: targetLanguage,
                context: recentContext(excluding: messageID)
            )

            updateMessage(messageID) {
                $0.state = .completed
                $0.translatedText = translatedText
                $0.targetLanguage = targetLanguage
            }
        } catch {
            failMessage(messageID, message: error.localizedDescription)
        }
    }

    private func processVoiceMessage(messageID: UUID, audioFileName: String?) async {
        isBusy = true
        publishState()
        defer {
            isBusy = false
            publishState()
        }

        refreshRuntimeStatus()

        do {
            let result: SpeechTranscriptResult

            if let audioFileName {
                result = try await speechService.transcribeSavedAudio(
                    named: audioFileName,
                    targetLanguage: targetLanguage,
                    preferredSourceLanguage: recentSourceLanguage
                )
            } else {
                result = try await speechService.stopRecordingAndTranscribe(
                    targetLanguage: targetLanguage,
                    preferredSourceLanguage: recentSourceLanguage
                )
            }

            recentSourceLanguage = result.language
            store.saveRecentSourceLanguage(result.language)

            updateMessage(messageID) {
                $0.sourceText = result.text
                $0.sourceLanguage = result.language
                $0.audioFileName = result.audioFileName
                $0.state = .translating
                $0.errorMessage = nil
            }

            let translatedText = try await onlineTranslationService.translate(
                text: result.text,
                source: result.language,
                target: targetLanguage,
                context: recentContext(excluding: messageID)
            )

            updateMessage(messageID) {
                $0.state = .completed
                $0.translatedText = translatedText
                $0.targetLanguage = targetLanguage
            }
        } catch {
            failMessage(messageID, message: error.localizedDescription)
        }
    }

    private func refreshRuntimeStatus() {
        runtimeStatus = onlineTranslationService.runtimeStatus()
    }

    private func failMessage(_ messageID: UUID, message: String) {
        updateMessage(messageID) {
            $0.state = .failed
            $0.errorMessage = message
        }
        onUserMessage?(message)
    }

    private func updateMessage(_ id: UUID, mutation: (inout ChatMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else {
            return
        }

        mutation(&messages[index])
        persistMessages()
        publishState()
    }

    private func persistMessages() {
        store.saveMessages(messages)
    }

    private func publishState() {
        let state = OnlineTranslationViewState(
            messages: messages,
            targetLanguage: targetLanguage,
            isRecording: isRecording,
            isBusy: isBusy,
            statusText: currentStatusText(),
            providerSummary: "\(runtimeStatus.providerName) · \(runtimeStatus.modelName) · 在线翻译",
            runtimeHeadline: runtimeStatus.headline,
            runtimeDetail: runtimeStatus.detail,
            canTranslate: runtimeStatus.isAvailable,
            needsAPIKey: runtimeStatus.needsAPIKey
        )
        onStateChange?(state)
    }

    private func currentStatusText() -> String {
        if isRecording {
            return "正在录音，再点一次麦克风即可结束并发送到 DeepSeek 在线翻译。"
        }
        if isBusy {
            return "正在请求 DeepSeek 在线翻译，请稍候。"
        }
        if runtimeStatus.isAvailable {
            return "自动识别源语言，并通过 DeepSeek 在线翻译生成译文。"
        }
        return runtimeStatus.detail
    }

    private func unavailableInteractionMessage() -> String? {
        guard !runtimeStatus.isAvailable else {
            return nil
        }
        return runtimeStatus.detail
    }

    private func recentContext(excluding messageID: UUID, limit: Int = 3) -> [TranslationContextTurn] {
        messages
            .filter { $0.id != messageID && $0.state == .completed && !$0.translatedText.isEmpty }
            .suffix(limit)
            .compactMap { message in
                guard let sourceLanguage = message.sourceLanguage else {
                    return nil
                }
                return TranslationContextTurn(
                    sourceLanguage: sourceLanguage,
                    targetLanguage: message.targetLanguage,
                    sourceText: message.sourceText,
                    translatedText: message.translatedText
                )
            }
    }
}

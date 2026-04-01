import Foundation

struct AITranslationViewState {
    let messages: [ChatMessage]
    let targetLanguage: AppLanguage
    let isRecording: Bool
    let isBusy: Bool
    let isPreparingModel: Bool
    let statusText: String
    let modelSummary: String
    let runtimeHeadline: String
    let runtimeDetail: String
    let canTranslate: Bool
    let needsModelPreparation: Bool
}

@MainActor
final class AITranslationViewModel {
    var onStateChange: ((AITranslationViewState) -> Void)?
    var onUserMessage: ((String) -> Void)?

    private let store: ConversationStore
    private let detector: LanguageDetecting
    private let aiTranslationService: AITranslationServing
    private let speechService: SpeechTranscribing

    private var messages: [ChatMessage] = []
    private var targetLanguage: AppLanguage
    private var recentSourceLanguage: AppLanguage?
    private var isRecording = false
    private var isBusy = false
    private var isPreparingModel = false
    private var runtimeStatus: AITranslationRuntimeStatus
    private var hasAttemptedAutomaticModelPreparation = false
    private var lastModelPreparationError: String?
    private var messageTasks: [UUID: Task<Void, Never>] = [:]

    init(
        store: ConversationStore,
        detector: LanguageDetecting,
        aiTranslationService: AITranslationServing,
        speechService: SpeechTranscribing
    ) {
        self.store = store
        self.detector = detector
        self.aiTranslationService = aiTranslationService
        self.speechService = speechService
        targetLanguage = store.loadTargetLanguage()
        recentSourceLanguage = store.loadRecentSourceLanguage()
        runtimeStatus = aiTranslationService.runtimeStatus()
    }

    func load() {
        messages = store.loadMessages()
        refreshRuntimeStatus()
        publishState()
        ensureModelPreparedIfNeeded(userInitiated: false)
    }

    func selectTargetLanguage(_ language: AppLanguage) {
        cancelRunningTasks(reason: "目标语言已切换，之前未完成的 AI 翻译任务已取消。", notifyUser: false)
        targetLanguage = language
        store.saveTargetLanguage(language)
        refreshRuntimeStatus()
        publishState()
        onUserMessage?("已切换到\(language.displayName)，之前未完成的 AI 翻译任务已取消。")
    }

    func sendText(_ rawText: String) {
        refreshRuntimeStatus()
        ensureModelPreparedIfNeeded(userInitiated: false)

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

        let task = Task { [weak self] in
            guard let self else {
                return
            }
            await processTextMessage(messageID: message.id, text: normalized)
        }
        messageTasks[message.id] = task
    }

    func toggleRecording() {
        refreshRuntimeStatus()
        ensureModelPreparedIfNeeded(userInitiated: false)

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
            let task = Task { [weak self] in
                guard let self else {
                    return
                }
                await processTextMessage(messageID: id, text: message.sourceText)
            }
            messageTasks[id] = task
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

            let task = Task { [weak self] in
                guard let self else {
                    return
                }
                await processVoiceMessage(messageID: id, audioFileName: audioFileName)
            }
            messageTasks[id] = task
        }
    }

    func showModelInfo() -> AITranslationRuntimeStatus {
        refreshRuntimeStatus()
        return runtimeStatus
    }

    func retryPreparingModel() {
        ensureModelPreparedIfNeeded(userInitiated: true, forceRetry: true)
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

        let task = Task { [weak self] in
            guard let self else {
                return
            }
            await processVoiceMessage(messageID: message.id, audioFileName: nil)
        }
        messageTasks[message.id] = task
    }

    private func processTextMessage(messageID: UUID, text: String) async {
        isBusy = true
        publishState()
        defer {
            messageTasks[messageID] = nil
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
            let translatedText = try await aiTranslationService.translate(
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
        } catch is CancellationError {
            markMessageCancelled(messageID)
        } catch {
            failMessage(messageID, message: error.localizedDescription)
        }
    }

    private func processVoiceMessage(messageID: UUID, audioFileName: String?) async {
        isBusy = true
        publishState()
        defer {
            messageTasks[messageID] = nil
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

            let translatedText = try await aiTranslationService.translate(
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
        } catch is CancellationError {
            markMessageCancelled(messageID)
        } catch {
            failMessage(messageID, message: error.localizedDescription)
        }
    }

    private func refreshRuntimeStatus() {
        runtimeStatus = aiTranslationService.runtimeStatus()
    }

    private func ensureModelPreparedIfNeeded(userInitiated: Bool, forceRetry: Bool = false) {
        guard !isPreparingModel else {
            return
        }

        refreshRuntimeStatus()

        guard runtimeStatus.needsModelPreparation else {
            lastModelPreparationError = nil
            return
        }

        if !forceRetry, hasAttemptedAutomaticModelPreparation {
            return
        }

        if !forceRetry {
            hasAttemptedAutomaticModelPreparation = true
        }

        lastModelPreparationError = nil
        isPreparingModel = true
        publishState()

        Task {
            do {
                try await aiTranslationService.prepareRecommendedModelIfNeeded()

                await MainActor.run {
                    self.lastModelPreparationError = nil
                    if userInitiated {
                        self.onUserMessage?("Qwen 离线模型已准备完成。")
                    }
                }
            } catch {
                await MainActor.run {
                    self.lastModelPreparationError = error.localizedDescription
                    if userInitiated || forceRetry {
                        self.onUserMessage?(error.localizedDescription)
                    }
                }
            }

            await MainActor.run {
                self.isPreparingModel = false
                self.refreshRuntimeStatus()
                self.publishState()
            }
        }
    }

    private func failMessage(_ messageID: UUID, message: String) {
        updateMessage(messageID) {
            $0.state = .failed
            $0.errorMessage = message
        }
        onUserMessage?(message)
    }

    private func markMessageCancelled(_ messageID: UUID) {
        updateMessage(messageID) {
            $0.state = .failed
            $0.errorMessage = "目标语言已切换，之前未完成的 AI 翻译任务已取消。"
        }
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
        let state = AITranslationViewState(
            messages: messages,
            targetLanguage: targetLanguage,
            isRecording: isRecording,
            isBusy: isBusy,
            isPreparingModel: isPreparingModel,
            statusText: currentStatusText(),
            modelSummary: "\(runtimeStatus.modelName) · 设备端 AI 翻译",
            runtimeHeadline: currentRuntimeHeadline(),
            runtimeDetail: currentRuntimeDetail(),
            canTranslate: runtimeStatus.isAvailable,
            needsModelPreparation: runtimeStatus.needsModelPreparation
        )
        onStateChange?(state)
    }

    private func currentStatusText() -> String {
        if isPreparingModel {
            return "正在自动准备 Qwen 离线模型，优先导入预置文件，未找到时会联网下载一次。"
        }
        if isRecording {
            return "正在录音，再点一次麦克风即可结束并交给本地 AI 翻译。"
        }
        if isBusy {
            return "正在进行本地识别或 AI 生成，请稍候。"
        }
        if runtimeStatus.isAvailable {
            return "自动识别源语言，并通过 Qwen 本地模型结合最近三轮上下文生成译文。"
        }
        if runtimeStatus.needsModelPreparation {
            if lastModelPreparationError != nil {
                return "Qwen 模型自动准备失败，可点“重新准备”再试。"
            }
            return "正在等待自动准备 Qwen 离线模型，准备完成后即可断网使用。"
        }
        return runtimeStatus.detail
    }

    private func currentRuntimeHeadline() -> String {
        if isPreparingModel {
            return "正在自动准备 Qwen 离线模型"
        }
        if runtimeStatus.needsModelPreparation, lastModelPreparationError != nil {
            return "自动准备 Qwen 模型失败"
        }
        return runtimeStatus.headline
    }

    private func currentRuntimeDetail() -> String {
        if isPreparingModel {
            return "应用会先尝试导入随包预置模型；如果当前安装包没有内置模型，则会在首次可联网时自动下载一次。准备完成后即转为纯离线使用。"
        }
        if runtimeStatus.needsModelPreparation, let lastModelPreparationError {
            return "\(runtimeStatus.detail)\n\n最近一次自动准备失败：\(lastModelPreparationError)"
        }
        return runtimeStatus.detail
    }

    private func unavailableInteractionMessage() -> String? {
        if isPreparingModel {
            return "正在自动准备 Qwen 离线模型，请等待准备完成后再试。"
        }

        guard !runtimeStatus.isAvailable else {
            return nil
        }

        if runtimeStatus.needsModelPreparation {
            if let lastModelPreparationError {
                return "离线 AI 模型还没有准备好：\(lastModelPreparationError)"
            }
            return "Qwen 离线模型正在自动准备中，请稍后再试。"
        }

        return currentRuntimeDetail()
    }

    private func recentContext(excluding messageID: UUID, limit: Int = 3) -> [TranslationContextTurn] {
        messages
            .filter { $0.id != messageID && $0.state == .completed && !$0.translatedText.isEmpty && $0.sourceLanguage != nil }
            .suffix(limit)
            .map {
                TranslationContextTurn(
                    sourceLanguage: $0.sourceLanguage ?? $0.targetLanguage,
                    targetLanguage: $0.targetLanguage,
                    sourceText: $0.sourceText,
                    translatedText: $0.translatedText
                )
            }
    }

    private func cancelRunningTasks(reason: String, notifyUser: Bool) {
        for (messageID, task) in messageTasks {
            task.cancel()
            markMessageCancelled(messageID)
        }
        messageTasks.removeAll()
        isBusy = false
        if notifyUser {
            onUserMessage?(reason)
        }
    }
}

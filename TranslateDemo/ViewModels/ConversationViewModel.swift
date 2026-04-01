import Foundation

struct ConversationViewState {
    let messages: [ChatMessage]
    let targetLanguage: AppLanguage
    let isRecording: Bool
    let isBusy: Bool
    let statusText: String
    let modelSummary: String
    let packSummaries: [LanguagePackSummary]
}

@MainActor
final class ConversationViewModel {
    var onStateChange: ((ConversationViewState) -> Void)?
    var onUserMessage: ((String) -> Void)?

    private let store: ConversationStore
    private let detector: LanguageDetecting
    private let translationService: TranslationServing
    private let speechService: SpeechTranscribing

    private var messages: [ChatMessage] = []
    private var targetLanguage: AppLanguage
    private var recentSourceLanguage: AppLanguage?
    private var isRecording = false
    private var isBusy = false
    private var packSummaries: [LanguagePackSummary] = []
    private var messageTasks: [UUID: Task<Void, Never>] = [:]
    private var activePackDownloadTask: Task<Void, Never>?
    private var activePackDownloadLanguage: AppLanguage?

    init(
        store: ConversationStore,
        detector: LanguageDetecting,
        translationService: TranslationServing,
        speechService: SpeechTranscribing
    ) {
        self.store = store
        self.detector = detector
        self.translationService = translationService
        self.speechService = speechService
        targetLanguage = store.loadTargetLanguage()
        recentSourceLanguage = store.loadRecentSourceLanguage()
    }

    func load() {
        messages = store.loadMessages()
        publishState()

        Task {
            await refreshPackSummaries()
        }
    }

    func selectTargetLanguage(_ language: AppLanguage) {
        let downloadingLanguage = activePackDownloadLanguage
        cancelRunningWork(reason: "目标语言已切换，之前未完成的翻译任务已取消。", notifyUser: false)
        targetLanguage = language
        store.saveTargetLanguage(language)
        publishState()

        if let downloadingLanguage {
            if downloadingLanguage == language {
                onUserMessage?("\(language.displayName) 的离线包准备已取消。切换到这个译向后，请重新下载当前译向需要的离线包。")
            } else {
                onUserMessage?("已切换到\(language.displayName)。当前译向可以继续使用；之前 \(downloadingLanguage.displayName) 的未完成下载和翻译任务已取消。")
            }
        } else {
            onUserMessage?("已切换到\(language.displayName)，之前未完成的翻译任务已取消。")
        }

        Task {
            await refreshPackSummaries()
        }
    }

    func currentPackSummaries() -> [LanguagePackSummary] {
        packSummaries
    }

    func sendText(_ rawText: String) {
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

    func downloadAssets(for language: AppLanguage) {
        activePackDownloadTask?.cancel()
        translationService.cancelPendingOperations()
        activePackDownloadLanguage = language
        isBusy = true
        publishState()

        let task = Task { [weak self] in
            guard let self else {
                return
            }
            defer {
                isBusy = false
                activePackDownloadLanguage = nil
                publishState()
            }

            do {
                try await speechService.ensureSpeechPack(for: language)
                if language != targetLanguage {
                    try await translationService.prefetchTranslation(source: language, target: targetLanguage)
                }
                onUserMessage?("\(language.displayName) 离线包已准备。")
            } catch is CancellationError {
                onUserMessage?("已取消 \(language.displayName) 离线包准备。")
            } catch let error as TranslationServiceError where {
                if case .cancelled = error { return true }
                return false
            }() {
                onUserMessage?("已取消 \(language.displayName) 离线包准备。")
            } catch {
                onUserMessage?(error.localizedDescription)
            }

            await refreshPackSummaries()
        }
        activePackDownloadTask = task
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
            let packStatus = await translationService.packStatus(source: detectedLanguage, target: targetLanguage)
            if packStatus == .downloadable || packStatus == .downloading {
                updateMessage(messageID) {
                    $0.state = .downloading
                }
            }

            let translatedText = try await translationService.translate(
                text: text,
                source: detectedLanguage,
                target: targetLanguage
            )

            updateMessage(messageID) {
                $0.state = .completed
                $0.translatedText = translatedText
                $0.targetLanguage = targetLanguage
            }
        } catch let error as TranslationServiceError where {
            if case .cancelled = error { return true }
            return false
        }() {
            markMessageCancelled(messageID)
        } catch {
            failMessage(messageID, message: error.localizedDescription)
        }

        await refreshPackSummaries()
    }

    private func processVoiceMessage(messageID: UUID, audioFileName: String?) async {
        isBusy = true
        publishState()
        defer {
            messageTasks[messageID] = nil
            isBusy = false
            publishState()
        }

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

            let packStatus = await translationService.packStatus(source: result.language, target: targetLanguage)
            if packStatus == .downloadable || packStatus == .downloading {
                updateMessage(messageID) {
                    $0.state = .downloading
                }
            }

            let translatedText = try await translationService.translate(
                text: result.text,
                source: result.language,
                target: targetLanguage
            )

            updateMessage(messageID) {
                $0.state = .completed
                $0.translatedText = translatedText
                $0.targetLanguage = targetLanguage
            }
        } catch let error as TranslationServiceError where {
            if case .cancelled = error { return true }
            return false
        }() {
            markMessageCancelled(messageID)
        } catch {
            failMessage(messageID, message: error.localizedDescription)
        }

        await refreshPackSummaries()
    }

    private func refreshPackSummaries() async {
        var summaries: [LanguagePackSummary] = []

        for language in AppLanguage.allCases {
            let speechStatus = await speechService.speechPackStatus(for: language)
            let translationStatus: OfflinePackAvailability

            if language == targetLanguage {
                translationStatus = .installed
            } else {
                translationStatus = await translationService.packStatus(source: language, target: targetLanguage)
            }

            summaries.append(
                LanguagePackSummary(
                    language: language,
                    speechStatus: speechStatus,
                    translationStatus: translationStatus
                )
            )
        }

        packSummaries = summaries
        publishState()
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
            $0.errorMessage = "目标语言已切换，之前未完成的翻译任务已取消。"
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
        let installedSpeechCount = packSummaries.filter { $0.speechStatus == .installed }.count
        let state = ConversationViewState(
            messages: messages,
            targetLanguage: targetLanguage,
            isRecording: isRecording,
            isBusy: isBusy,
            statusText: currentStatusText(),
            modelSummary: "语音包已安装 \(installedSpeechCount) / \(AppLanguage.allCases.count)，当前译向 \(targetLanguage.displayName)",
            packSummaries: packSummaries
        )
        onStateChange?(state)
    }

    private func currentStatusText() -> String {
        if let activePackDownloadLanguage {
            if activePackDownloadLanguage == targetLanguage {
                return "\(activePackDownloadLanguage.displayName) 的离线包正在下载中。完成前请不要依赖这个译向刚新增的离线能力；如需立即翻译，请先切换到已准备好的目标语言。"
            }
            return "\(activePackDownloadLanguage.displayName) 离线包正在下载中。当前目标语言仍可正常使用；切换目标语言会取消上一条未完成任务。"
        }
        if isRecording {
            return "正在录音，再点一次麦克风即可结束并开始离线转写。"
        }
        if isBusy {
            return "正在处理本地识别或翻译，请稍候。"
        }
        return "自动识别源语言，无需手动切换。"
    }

    private func cancelRunningWork(reason: String, notifyUser: Bool = true) {
        activePackDownloadTask?.cancel()
        activePackDownloadTask = nil
        activePackDownloadLanguage = nil

        for (messageID, task) in messageTasks {
            task.cancel()
            markMessageCancelled(messageID)
        }
        messageTasks.removeAll()

        translationService.cancelPendingOperations()

        if notifyUser, isBusy {
            onUserMessage?(reason)
        }
        isBusy = false
    }
}

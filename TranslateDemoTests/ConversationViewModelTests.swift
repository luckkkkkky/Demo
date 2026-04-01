import XCTest
@testable import TranslateDemo

@MainActor
final class ConversationViewModelTests: XCTestCase {
    private var temporaryDirectories: [URL] = []
    private var suiteNames: [String] = []

    override func tearDown() {
        let fileManager = FileManager.default

        for directory in temporaryDirectories {
            try? fileManager.removeItem(at: directory)
        }

        for suiteName in suiteNames {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }

        temporaryDirectories.removeAll()
        suiteNames.removeAll()
        super.tearDown()
    }

    func testLoadPublishesPersistedMessagesAndPackSummaries() async {
        let store = makeStore(targetLanguage: .japanese)
        let savedMessage = ChatMessage(
            id: UUID(),
            sourceText: "Hello",
            translatedText: "こんにちは",
            sourceLanguage: .english,
            targetLanguage: .japanese,
            inputMode: .keyboard,
            createdAt: Date(timeIntervalSince1970: 888),
            state: .completed,
            errorMessage: nil,
            audioFileName: nil
        )
        store.saveMessages([savedMessage])

        let detector = MockLanguageDetector()
        let translation = MockTranslationService()
        let speech = MockSpeechService()
        let sut = ConversationViewModel(
            store: store,
            detector: detector,
            translationService: translation,
            speechService: speech
        )

        var receivedStates: [ConversationViewState] = []
        sut.onStateChange = { receivedStates.append($0) }

        sut.load()
        await waitUntil { receivedStates.last?.packSummaries.count == AppLanguage.allCases.count }

        XCTAssertEqual(receivedStates.last?.messages, [savedMessage])
        XCTAssertEqual(receivedStates.last?.targetLanguage, .japanese)
        XCTAssertEqual(receivedStates.last?.packSummaries.count, AppLanguage.allCases.count)
    }

    func testSendTextRejectsWhitespaceInput() {
        let sut = makeSUT(targetLanguage: .chinese)

        sut.viewModel.sendText("  \n ")

        XCTAssertEqual(sut.userMessages, ["请输入要翻译的文字。"])
        XCTAssertEqual(sut.store.loadMessages(), [])
    }

    func testSendTextCompletesTranslationAndPersistsRecentLanguage() async throws {
        let sut = makeSUT(targetLanguage: .chinese)
        sut.detector.detectedLanguage = .english
        sut.translation.packStatuses[LanguagePair(source: .english, target: .chinese)] = .downloadable
        sut.translation.translateResult = .success("你好")
        sut.viewModel.load()
        await waitUntil { sut.states.last?.packSummaries.count == AppLanguage.allCases.count }

        sut.viewModel.sendText("Hello")
        await waitUntil { sut.states.last?.messages.last?.state == .completed }

        let lastMessage = try XCTUnwrap(sut.states.last?.messages.last)
        XCTAssertEqual(lastMessage.sourceLanguage, .english)
        XCTAssertEqual(lastMessage.targetLanguage, .chinese)
        XCTAssertEqual(lastMessage.translatedText, "你好")
        XCTAssertTrue(sut.states.contains { $0.messages.last?.state == .downloading })
        XCTAssertEqual(
            sut.translation.translateCalls,
            [MockTranslationService.TranslateCall(text: "Hello", source: .english, target: .chinese)]
        )
        XCTAssertEqual(sut.store.loadRecentSourceLanguage(), .english)
    }

    func testSendTextFailsWhenLanguageCannotBeDetected() async {
        let sut = makeSUT(targetLanguage: .chinese)
        sut.viewModel.load()
        await waitUntil { sut.states.last?.packSummaries.count == AppLanguage.allCases.count }

        sut.viewModel.sendText("???")
        await waitUntil { sut.states.last?.messages.last?.state == .failed }

        XCTAssertEqual(sut.states.last?.messages.last?.errorMessage, "未能识别这段文字的语言，请尝试换一种表达。")
        XCTAssertEqual(sut.userMessages.last, "未能识别这段文字的语言，请尝试换一种表达。")
        XCTAssertTrue(sut.translation.translateCalls.isEmpty)
    }

    func testSelectTargetLanguageUpdatesStateAndStore() async {
        let sut = makeSUT(targetLanguage: .english)
        sut.viewModel.load()
        await waitUntil { sut.states.last?.packSummaries.count == AppLanguage.allCases.count }

        sut.viewModel.selectTargetLanguage(.korean)
        await waitUntil { sut.states.last?.targetLanguage == .korean }

        XCTAssertEqual(sut.states.last?.targetLanguage, .korean)
        XCTAssertEqual(sut.store.loadTargetLanguage(), .korean)
    }

    func testDownloadAssetsRequestsSpeechAndTranslationPreparation() async {
        let sut = makeSUT(targetLanguage: .chinese)
        sut.viewModel.load()
        await waitUntil { sut.states.last?.packSummaries.count == AppLanguage.allCases.count }

        sut.viewModel.downloadAssets(for: .english)
        await waitUntil { sut.userMessages.last == "英文 离线包已准备。" }

        XCTAssertEqual(sut.speech.ensureSpeechPackCalls, [.english])
        XCTAssertEqual(sut.translation.prefetchCalls, [LanguagePair(source: .english, target: .chinese)])
    }

    func testDownloadAssetsSkipsTranslationPreparationWhenLanguageMatchesTarget() async {
        let sut = makeSUT(targetLanguage: .chinese)
        sut.viewModel.load()
        await waitUntil { sut.states.last?.packSummaries.count == AppLanguage.allCases.count }

        sut.viewModel.downloadAssets(for: .chinese)
        await waitUntil { sut.userMessages.last == "中文 离线包已准备。" }

        XCTAssertEqual(sut.speech.ensureSpeechPackCalls, [.chinese])
        XCTAssertTrue(sut.translation.prefetchCalls.isEmpty)
    }

    func testToggleRecordingStartsWhenPermissionGranted() async {
        let sut = makeSUT(targetLanguage: .chinese)
        sut.speech.microphonePermissionGranted = true

        sut.viewModel.toggleRecording()
        await waitUntil { sut.states.last?.isRecording == true }

        XCTAssertEqual(sut.speech.startRecordingCallCount, 1)
        XCTAssertTrue(sut.states.last?.isRecording == true)
    }

    func testToggleRecordingShowsErrorWhenPermissionDenied() async {
        let sut = makeSUT(targetLanguage: .chinese)
        sut.speech.microphonePermissionGranted = false

        sut.viewModel.toggleRecording()
        await waitUntil { sut.userMessages.last == SpeechServiceError.microphonePermissionDenied.localizedDescription }

        XCTAssertFalse(sut.states.last?.isRecording ?? false)
        XCTAssertEqual(sut.userMessages.last, "请先允许麦克风权限后再使用语音输入。")
    }

    func testToggleRecordingTwiceProcessesVoiceMessage() async throws {
        let sut = makeSUT(targetLanguage: .chinese)
        sut.speech.microphonePermissionGranted = true
        sut.speech.stopRecordingResult = .success(
            SpeechTranscriptResult(text: "Bonjour", language: .french, audioFileName: "voice.m4a")
        )
        sut.translation.translateResult = .success("你好")

        sut.viewModel.toggleRecording()
        await waitUntil { sut.states.last?.isRecording == true }

        sut.viewModel.toggleRecording()
        await waitUntil { sut.states.last?.messages.last?.state == .completed }

        let lastMessage = try XCTUnwrap(sut.states.last?.messages.last)
        XCTAssertEqual(lastMessage.inputMode, .voice)
        XCTAssertEqual(lastMessage.sourceText, "Bonjour")
        XCTAssertEqual(lastMessage.sourceLanguage, .french)
        XCTAssertEqual(lastMessage.audioFileName, "voice.m4a")
        XCTAssertEqual(lastMessage.translatedText, "你好")
        XCTAssertEqual(sut.speech.stopRecordingCallCount, 1)
    }

    func testRetryMessageRetriesFailedKeyboardMessage() async throws {
        let sut = makeSUT(targetLanguage: .chinese)
        sut.detector.detectedLanguage = .english
        sut.translation.translateResult = .failure(MockFailure.expected("第一次失败"))

        sut.viewModel.sendText("Retry me")
        await waitUntil { sut.states.last?.messages.last?.state == .failed }

        let messageID = try XCTUnwrap(sut.states.last?.messages.last?.id)
        sut.translation.translateResult = .success("重试成功")

        sut.viewModel.retryMessage(id: messageID)
        await waitUntil { sut.states.last?.messages.last?.state == .completed }

        XCTAssertEqual(sut.states.last?.messages.last?.translatedText, "重试成功")
        XCTAssertEqual(sut.translation.translateCalls.count, 2)
    }

    func testRetryVoiceMessageWithoutAudioFileShowsError() async throws {
        let store = makeStore(targetLanguage: .english)
        store.saveMessages([ChatMessage.draftVoiceMessage(targetLanguage: .english)])
        let detector = MockLanguageDetector()
        let translation = MockTranslationService()
        let speech = MockSpeechService()
        let sut = ConversationViewModel(
            store: store,
            detector: detector,
            translationService: translation,
            speechService: speech
        )

        var userMessages: [String] = []
        sut.onUserMessage = { userMessages.append($0) }
        sut.load()
        await waitUntil { sut.currentPackSummaries().count == AppLanguage.allCases.count }

        let messageID = try XCTUnwrap(store.loadMessages().first?.id)
        sut.retryMessage(id: messageID)

        XCTAssertEqual(userMessages.last, "这条语音消息缺少录音文件，请重新录音。")
    }

    private func makeSUT(targetLanguage: AppLanguage) -> ViewModelHarness {
        let store = makeStore(targetLanguage: targetLanguage)
        let detector = MockLanguageDetector()
        let translation = MockTranslationService()
        let speech = MockSpeechService()
        let viewModel = ConversationViewModel(
            store: store,
            detector: detector,
            translationService: translation,
            speechService: speech
        )

        let harness = ViewModelHarness(
            viewModel: viewModel,
            store: store,
            detector: detector,
            translation: translation,
            speech: speech
        )
        viewModel.onStateChange = { harness.states.append($0) }
        viewModel.onUserMessage = { harness.userMessages.append($0) }
        return harness
    }

    private func makeStore(targetLanguage: AppLanguage) -> ConversationStore {
        let suiteName = "ConversationViewModelTests.\(UUID().uuidString)"
        suiteNames.append(suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        temporaryDirectories.append(directory)
        let store = ConversationStore(defaults: defaults, baseDirectoryURL: directory)
        store.saveTargetLanguage(targetLanguage)
        return store
    }

    private func waitUntil(
        timeout: TimeInterval = 2,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @escaping () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return
            }

            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTFail("Timed out waiting for condition.", file: file, line: line)
    }
}

private final class ViewModelHarness {
    let viewModel: ConversationViewModel
    let store: ConversationStore
    let detector: MockLanguageDetector
    let translation: MockTranslationService
    let speech: MockSpeechService
    var states: [ConversationViewState] = []
    var userMessages: [String] = []

    init(
        viewModel: ConversationViewModel,
        store: ConversationStore,
        detector: MockLanguageDetector,
        translation: MockTranslationService,
        speech: MockSpeechService
    ) {
        self.viewModel = viewModel
        self.store = store
        self.detector = detector
        self.translation = translation
        self.speech = speech
    }
}

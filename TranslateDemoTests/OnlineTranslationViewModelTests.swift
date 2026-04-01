import XCTest
@testable import TranslateDemo

@MainActor
final class OnlineTranslationViewModelTests: XCTestCase {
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

    func testSendTextShowsUnavailableMessageWhenAPIKeyMissing() async {
        let sut = makeSUT(targetLanguage: .english)
        sut.translation.status = OnlineTranslationRuntimeStatus(
            providerName: "DeepSeek",
            modelName: "deepseek-chat",
            isAvailable: false,
            needsAPIKey: true,
            headline: "等待配置 DeepSeek API Key",
            detail: "在线翻译页已经接入 DeepSeek，但当前调试包里还没有可用的 API Key。"
        )

        sut.viewModel.load()
        sut.viewModel.sendText("你好")
        await waitUntil { sut.userMessages.last != nil }

        XCTAssertEqual(sut.userMessages.last, "在线翻译页已经接入 DeepSeek，但当前调试包里还没有可用的 API Key。")
        XCTAssertTrue(sut.translation.translateCalls.isEmpty)
    }

    func testSendTextCompletesTranslationAndPersistsRecentLanguage() async throws {
        let sut = makeSUT(targetLanguage: .english)
        sut.detector.detectedLanguage = .chinese
        sut.translation.translateResult = .success("Take a look at the scenery")

        sut.viewModel.load()
        sut.viewModel.sendText("看看风景")
        await waitUntil { sut.states.last?.messages.last?.state == .completed }

        let lastMessage = try XCTUnwrap(sut.states.last?.messages.last)
        XCTAssertEqual(lastMessage.sourceLanguage, .chinese)
        XCTAssertEqual(lastMessage.translatedText, "Take a look at the scenery")
        XCTAssertEqual(
            sut.translation.translateCalls,
            [MockOnlineTranslationService.TranslateCall(text: "看看风景", source: .chinese, target: .english, context: [])]
        )
        XCTAssertEqual(sut.store.loadRecentSourceLanguage(), .chinese)
    }

    func testVoiceInputUsesDeepSeekTranslation() async throws {
        let sut = makeSUT(targetLanguage: .english)
        sut.speech.microphonePermissionGranted = true
        sut.speech.stopRecordingResult = .success(
            SpeechTranscriptResult(text: "Bonjour", language: .french, audioFileName: "voice.m4a")
        )
        sut.translation.translateResult = .success("Hello")

        sut.viewModel.load()
        sut.viewModel.toggleRecording()
        await waitUntil { sut.states.last?.isRecording == true }

        sut.viewModel.toggleRecording()
        await waitUntil { sut.states.last?.messages.last?.state == .completed }

        let lastMessage = try XCTUnwrap(sut.states.last?.messages.last)
        XCTAssertEqual(lastMessage.inputMode, .voice)
        XCTAssertEqual(lastMessage.sourceText, "Bonjour")
        XCTAssertEqual(lastMessage.translatedText, "Hello")
    }

    private func makeSUT(targetLanguage: AppLanguage) -> OnlineViewModelHarness {
        let store = makeStore(targetLanguage: targetLanguage)
        let detector = MockLanguageDetector()
        let translation = MockOnlineTranslationService()
        let speech = MockSpeechService()
        let viewModel = OnlineTranslationViewModel(
            store: store,
            detector: detector,
            onlineTranslationService: translation,
            speechService: speech
        )

        let harness = OnlineViewModelHarness(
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
        let suiteName = "OnlineTranslationViewModelTests.\(UUID().uuidString)"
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

private final class OnlineViewModelHarness {
    let viewModel: OnlineTranslationViewModel
    let store: ConversationStore
    let detector: MockLanguageDetector
    let translation: MockOnlineTranslationService
    let speech: MockSpeechService
    var states: [OnlineTranslationViewState] = []
    var userMessages: [String] = []

    init(
        viewModel: OnlineTranslationViewModel,
        store: ConversationStore,
        detector: MockLanguageDetector,
        translation: MockOnlineTranslationService,
        speech: MockSpeechService
    ) {
        self.viewModel = viewModel
        self.store = store
        self.detector = detector
        self.translation = translation
        self.speech = speech
    }
}

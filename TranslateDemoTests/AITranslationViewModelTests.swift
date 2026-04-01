import XCTest
@testable import TranslateDemo

@MainActor
final class AITranslationViewModelTests: XCTestCase {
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

    func testSendTextPassesLastThreeCompletedTurnsAsContext() async throws {
        let store = makeStore(targetLanguage: .english)
        store.saveMessages([
            completedMessage(source: "你好", translated: "Hello", timestamp: 1),
            completedMessage(source: "谢谢", translated: "Thanks", timestamp: 2),
            completedMessage(source: "再见", translated: "Goodbye", timestamp: 3),
            completedMessage(source: "请坐", translated: "Have a seat", timestamp: 4)
        ])

        let detector = MockLanguageDetector()
        detector.detectedLanguage = .chinese
        let aiService = MockAITranslationService()
        aiService.translateResult = .success("How is the weather today?")
        let speech = MockSpeechService()
        let viewModel = AITranslationViewModel(
            store: store,
            detector: detector,
            aiTranslationService: aiService,
            speechService: speech
        )

        var states: [AITranslationViewState] = []
        viewModel.onStateChange = { states.append($0) }
        viewModel.load()
        viewModel.sendText("今天天气")

        await waitUntil { states.last?.messages.last?.state == .completed }

        let call = try XCTUnwrap(aiService.translateCalls.last)
        XCTAssertEqual(call.text, "今天天气")
        XCTAssertEqual(call.context.count, 3)
        XCTAssertEqual(call.context.map(\.sourceText), ["谢谢", "再见", "请坐"])
    }

    func testSwitchingTargetLanguageCancelsInFlightAITask() async throws {
        let store = makeStore(targetLanguage: .english)
        let detector = MockLanguageDetector()
        detector.detectedLanguage = .chinese
        let aiService = MockAITranslationService()
        aiService.translateHandler = { _, _, _, _ in
            try await Task.sleep(nanoseconds: 1_000_000_000)
            return "test"
        }
        let speech = MockSpeechService()
        let viewModel = AITranslationViewModel(
            store: store,
            detector: detector,
            aiTranslationService: aiService,
            speechService: speech
        )

        var states: [AITranslationViewState] = []
        viewModel.onStateChange = { states.append($0) }
        viewModel.load()
        viewModel.sendText("测试")
        viewModel.selectTargetLanguage(.japanese)

        await waitUntil {
            states.last?.messages.last?.errorMessage == "目标语言已切换，之前未完成的 AI 翻译任务已取消。"
        }

        XCTAssertEqual(states.last?.targetLanguage, .japanese)
        XCTAssertEqual(states.last?.messages.last?.state, .failed)
    }

    private func completedMessage(source: String, translated: String, timestamp: TimeInterval) -> ChatMessage {
        ChatMessage(
            id: UUID(),
            sourceText: source,
            translatedText: translated,
            sourceLanguage: .chinese,
            targetLanguage: .english,
            inputMode: .keyboard,
            createdAt: Date(timeIntervalSince1970: timestamp),
            state: .completed,
            errorMessage: nil,
            audioFileName: nil
        )
    }

    private func makeStore(targetLanguage: AppLanguage) -> ConversationStore {
        let suiteName = "AITranslationViewModelTests.\(UUID().uuidString)"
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

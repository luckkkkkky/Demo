import XCTest
@testable import TranslateDemo

@MainActor
final class AITranslationServiceTests: XCTestCase {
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

    func testCompactChineseFragmentAcceptsEnglishPhraseTranslation() async throws {
        let harness = makeHarness(runtimeOutputs: ["<translation>today's weather</translation>"])

        let translated = try await harness.service.translate(
            text: "今天天气",
            source: .chinese,
            target: .english,
            context: []
        )

        XCTAssertEqual(translated.lowercased(), "today's weather")
        XCTAssertEqual(harness.runtime.recordedMaxNewTokens, [24])
        XCTAssertEqual(harness.runtime.preferSingleLineFlags, [true])
        XCTAssertEqual(harness.runtime.applyChatTemplateFlags, [true])
    }

    func testCompactFragmentRetriesWhenModelEchoesSourceText() async throws {
        let harness = makeHarness(runtimeOutputs: ["<translation>测试</translation>", "<translation>test</translation>"])

        let translated = try await harness.service.translate(
            text: "测试",
            source: .chinese,
            target: .english,
            context: []
        )

        XCTAssertEqual(translated.lowercased(), "test")
        XCTAssertEqual(harness.runtime.prompts.count, 2)
        XCTAssertTrue(harness.runtime.prompts[0].contains("只输出 <translation>译文</translation>"))
        XCTAssertTrue(harness.runtime.prompts[1].contains("<translation>"))
    }

    func testCompactFragmentRetriesWhenOutputStillContainsChineseCharacters() async throws {
        let harness = makeHarness(
            runtimeOutputs: [
                "<translation>I'm 帅</translation>",
                "<translation>I'm handsome</translation>"
            ]
        )

        let translated = try await harness.service.translate(
            text: "我帅",
            source: .chinese,
            target: .english,
            context: []
        )

        XCTAssertEqual(translated, "I'm handsome")
        XCTAssertEqual(harness.runtime.prompts.count, 2)
    }

    func testTaggedMixedOutputExtractsTranslationOnly() async throws {
        let harness = makeHarness(
            runtimeOutputs: ["说明：\n<translation>Take a look at the scenery.</translation>\n谢谢"]
        )

        let translated = try await harness.service.translate(
            text: "看看风景",
            source: .chinese,
            target: .english,
            context: []
        )

        XCTAssertEqual(translated, "Take a look at the scenery.")
    }

    func testCompactFragmentFallsBackToRawPromptWhenChatTemplateOutputsStayInvalid() async throws {
        let harness = makeHarness(
            runtimeOutputs: [
                "<translation>测试</translation>",
                "说明：测试",
                "<translation>测试</translation>",
                "test"
            ]
        )

        let translated = try await harness.service.translate(
            text: "测试",
            source: .chinese,
            target: .english,
            context: []
        )

        XCTAssertEqual(translated.lowercased(), "test")
        XCTAssertEqual(harness.runtime.applyChatTemplateFlags, [true, true, true, false])
    }

    func testPromptIncludesUpToThreeTurnsOfContext() async throws {
        let harness = makeHarness(runtimeOutputs: ["<translation>How is the weather today?</translation>"])
        let context = [
            TranslationContextTurn(sourceLanguage: .chinese, targetLanguage: .english, sourceText: "早上好", translatedText: "Good morning"),
            TranslationContextTurn(sourceLanguage: .chinese, targetLanguage: .english, sourceText: "今天周几", translatedText: "What day is it today?"),
            TranslationContextTurn(sourceLanguage: .chinese, targetLanguage: .english, sourceText: "一起去吗", translatedText: "Shall we go together?")
        ]

        _ = try await harness.service.translate(
            text: "今天天气",
            source: .chinese,
            target: .english,
            context: context
        )

        let prompt = try XCTUnwrap(harness.runtime.prompts.first)
        XCTAssertTrue(prompt.contains("Recent translated turns"))
        XCTAssertTrue(prompt.contains("Good morning"))
        XCTAssertTrue(prompt.contains("What day is it today?"))
        XCTAssertTrue(prompt.contains("Shall we go together?"))
    }

    func testLongSentenceUsesExpandedBudget() async throws {
        let harness = makeHarness(
            runtimeOutputs: [
                """
                <translation>When the user is offline, the app should still preserve conversation history, keep the target language stable, and return a complete translation for longer sentences instead of truncating them.</translation>
                """
            ]
        )

        let translated = try await harness.service.translate(
            text: "当用户离线时，应用仍然需要保留对话历史、保持目标语言稳定，并且对较长句子返回完整译文，而不是被截断。",
            source: .chinese,
            target: .english,
            context: []
        )

        XCTAssertTrue(translated.contains("conversation history"))
        XCTAssertGreaterThanOrEqual(harness.runtime.recordedMaxNewTokens.first ?? 0, 96)
        XCTAssertEqual(harness.runtime.preferSingleLineFlags, [true])
    }

    private func makeHarness(runtimeOutputs: [String]) -> ServiceHarness {
        let suiteName = "AITranslationServiceTests.\(UUID().uuidString)"
        suiteNames.append(suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        temporaryDirectories.append(directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: directory.appendingPathComponent(QwenLocalModels.recommended.fileName).path,
            contents: Data("stub".utf8)
        )

        let modelStore = LocalAIModelStore(
            defaults: defaults,
            bundle: .main,
            baseDirectoryURL: directory,
            validateModelFileSize: false
        )
        let runtime = MockAIRuntime(outputs: runtimeOutputs)
        let service = QwenAITranslationService(
            modelStore: modelStore,
            runtime: runtime
        )

        return ServiceHarness(service: service, runtime: runtime)
    }
}

private struct ServiceHarness {
    let service: QwenAITranslationService
    let runtime: MockAIRuntime
}

private final class MockAIRuntime: LocalAITextGenerationRuntime {
    let runtimeName = "MockRuntime"
    let isRuntimeAvailable = true
    let runtimeBuildNumber: Int? = nil

    private var outputs: [String]
    private(set) var prompts: [String] = []
    private(set) var preferSingleLineFlags: [Bool] = []
    private(set) var recordedMaxNewTokens: [Int] = []
    private(set) var applyChatTemplateFlags: [Bool] = []

    init(outputs: [String]) {
        self.outputs = outputs
    }

    func generate(
        prompt: String,
        modelURL: URL,
        maxNewTokens: Int,
        preferSingleLineOutput: Bool,
        applyChatTemplate: Bool
    ) async throws -> String {
        prompts.append(prompt)
        preferSingleLineFlags.append(preferSingleLineOutput)
        recordedMaxNewTokens.append(maxNewTokens)
        applyChatTemplateFlags.append(applyChatTemplate)

        guard !outputs.isEmpty else {
            return ""
        }

        return outputs.removeFirst()
    }
}

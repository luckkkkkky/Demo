import XCTest

private enum UITestLaunchScenario: String {
    case aiModelMissing = "ai-model-missing"
    case aiDownloadFailure = "ai-download-failure"
    case aiTranslationFailure = "ai-translation-failure"
    case aiRuntimeUnavailable = "ai-runtime-unavailable"
}

final class AITranslationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testAIRuntimeUnavailableShowsBlockingState() throws {
        launchApp(with: .aiRuntimeUnavailable)

        XCTAssertTrue(app.otherElements["aiTranslation.screen"].waitForExistence(timeout: 5))
        let runtimeHeadline = app.staticTexts["aiTranslation.runtimeHeadline"]
        XCTAssertTrue(runtimeHeadline.waitForExistence(timeout: 5))
        XCTAssertEqual(runtimeHeadline.label, "当前构建未集成本地 AI 推理引擎")
        XCTAssertEqual(app.buttons["aiTranslation.modelAction"].label, "运行限制")
        XCTAssertFalse(app.buttons["aiComposer.send"].isEnabled)
        XCTAssertFalse(app.buttons["aiComposer.mic"].isEnabled)
    }

    func testAIModelAutoPreparationEnablesTranslation() throws {
        launchApp(with: .aiModelMissing)

        let runtimeHeadline = app.staticTexts["aiTranslation.runtimeHeadline"]
        XCTAssertTrue(runtimeHeadline.waitForExistence(timeout: 5))
        XCTAssertEqual(runtimeHeadline.label, "Qwen 离线翻译模型已就绪")

        let input = app.textViews["aiComposer.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("hello")

        let sendButton = app.buttons["aiComposer.send"]
        XCTAssertTrue(sendButton.isEnabled)
        sendButton.tap()

        let screen = app.otherElements["aiTranslation.screen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForElementValue(screen, containing: "translation=Hello from UI Test"))
    }

    func testAIAutoPreparationFailureShowsRetryState() throws {
        launchApp(with: .aiDownloadFailure)

        let runtimeHeadline = app.staticTexts["aiTranslation.runtimeHeadline"]
        XCTAssertTrue(runtimeHeadline.waitForExistence(timeout: 5))
        XCTAssertEqual(runtimeHeadline.label, "自动准备 Qwen 模型失败")
        XCTAssertEqual(app.buttons["aiTranslation.modelAction"].label, "重新准备")
        XCTAssertFalse(app.buttons["aiComposer.send"].isEnabled)
    }

    func testAITranslationFailureShowsErrorAndRetry() throws {
        launchApp(with: .aiTranslationFailure)

        let input = app.textViews["aiComposer.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("hello")
        app.buttons["aiComposer.send"].tap()

        let screen = app.otherElements["aiTranslation.screen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 5))
        XCTAssertTrue(
            waitForElementValue(
                screen,
                containing: "error=Qwen 离线模型未能生成有效译文，请换一种表达再试。|retry=1"
            )
        )
    }

    private func launchApp(with scenario: UITestLaunchScenario) {
        app.launchArguments = [
            "-ui-testing",
            "-ui-testing-open-ai-tab",
            "-ui-testing-scenario",
            scenario.rawValue
        ]
        app.launch()
    }

    @discardableResult
    private func waitForElementValue(_ element: XCUIElement, containing text: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate { _, _ in
            guard let value = element.value as? String else {
                return false
            }
            return value.contains(text)
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}

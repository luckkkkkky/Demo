import XCTest

final class LocalTranslationLayoutUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testLocalComposerKeepsCompactHeight() throws {
        app.launchArguments = ["-ui-testing"]
        app.launch()

        XCTAssertTrue(app.otherElements["localTranslation.screen"].waitForExistence(timeout: 5))

        let input = app.textViews["localComposer.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))

        let screenHeight = app.otherElements["localTranslation.screen"].frame.height
        XCTAssertLessThan(input.frame.height, screenHeight * 0.35)
        XCTAssertTrue(app.staticTexts["localTranslation.emptyState"].exists)
    }
}

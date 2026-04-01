import XCTest
@testable import TranslateDemo

final class AppLanguageAndModelTests: XCTestCase {
    func testFromLanguageIdentifierMapsSupportedPrefixes() {
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("zh-CN"), .chinese)
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("en-US"), .english)
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("ja-JP"), .japanese)
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("ko-KR"), .korean)
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("fr-FR"), .french)
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("de-DE"), .german)
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("ru-RU"), .russian)
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("es-ES"), .spanish)
        XCTAssertEqual(AppLanguage.fromLanguageIdentifier("it-IT"), .italian)
        XCTAssertNil(AppLanguage.fromLanguageIdentifier("pt-BR"))
    }

    func testDraftTextMessageUsesExpectedDefaults() {
        let message = ChatMessage.draftTextMessage(text: "Hello", targetLanguage: .chinese)

        XCTAssertEqual(message.sourceText, "Hello")
        XCTAssertEqual(message.translatedText, "")
        XCTAssertNil(message.sourceLanguage)
        XCTAssertEqual(message.targetLanguage, .chinese)
        XCTAssertEqual(message.inputMode, .keyboard)
        XCTAssertEqual(message.state, .detecting)
        XCTAssertNil(message.errorMessage)
        XCTAssertNil(message.audioFileName)
    }

    func testDraftVoiceMessageUsesExpectedDefaults() {
        let message = ChatMessage.draftVoiceMessage(targetLanguage: .english)

        XCTAssertEqual(message.sourceText, "正在处理语音输入…")
        XCTAssertEqual(message.translatedText, "")
        XCTAssertNil(message.sourceLanguage)
        XCTAssertEqual(message.targetLanguage, .english)
        XCTAssertEqual(message.inputMode, .voice)
        XCTAssertEqual(message.state, .transcribing)
        XCTAssertNil(message.errorMessage)
        XCTAssertNil(message.audioFileName)
    }

    func testLanguagePackSummaryTextReflectsStatuses() {
        let summary = LanguagePackSummary(
            language: .french,
            speechStatus: .installed,
            translationStatus: .downloadable
        )

        XCTAssertEqual(summary.summaryText, "法文 · 语音已安装 · 翻译可下载")
    }
}

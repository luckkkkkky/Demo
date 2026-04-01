import XCTest
@testable import TranslateDemo

final class LanguageDetectionServiceTests: XCTestCase {
    private let service = NaturalLanguageDetectionService()

    func testDetectLanguageReturnsNilForEmptyText() {
        XCTAssertNil(service.detectLanguage(for: "   "))
    }

    func testDetectLanguageRecognizesEnglishSample() {
        let detectedLanguage = service.detectLanguage(for: "Hello, how are you doing today? I would like to find the nearest station.")

        XCTAssertEqual(detectedLanguage, .english)
    }

    func testDetectLanguageTreatsHanOnlyShortPhraseAsChinese() {
        XCTAssertEqual(service.detectLanguage(for: "看看风景"), .chinese)
        XCTAssertGreaterThan(service.confidence(for: "看看风景", matching: .chinese), 0.9)
        XCTAssertLessThan(service.confidence(for: "看看风景", matching: .japanese), 0.3)
    }

    func testDetectLanguageTreatsKanaAsJapanese() {
        XCTAssertEqual(service.detectLanguage(for: "こんにちは"), .japanese)
        XCTAssertGreaterThan(service.confidence(for: "こんにちは", matching: .japanese), 0.9)
        XCTAssertLessThan(service.confidence(for: "こんにちは", matching: .chinese), 0.2)
    }

    func testConfidenceIsHigherForMatchingLanguage() {
        let sample = "Bonjour, je voudrais commander un cafe et demander mon chemin."
        let frenchConfidence = service.confidence(for: sample, matching: .french)
        let englishConfidence = service.confidence(for: sample, matching: .english)

        XCTAssertGreaterThan(frenchConfidence, englishConfidence)
        XCTAssertGreaterThan(frenchConfidence, 0)
    }
}

import Foundation

struct TranslationContextTurn: Equatable {
    let sourceLanguage: AppLanguage
    let targetLanguage: AppLanguage
    let sourceText: String
    let translatedText: String
}

import Foundation
import NaturalLanguage

protocol LanguageDetecting {
    func detectLanguage(for text: String) -> AppLanguage?
    func confidence(for text: String, matching language: AppLanguage) -> Double
}

final class NaturalLanguageDetectionService: LanguageDetecting {
    func detectLanguage(for text: String) -> AppLanguage? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            return nil
        }

        if let heuristicLanguage = TextLanguageHeuristics.dominantLanguage(for: normalized) {
            return heuristicLanguage
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(normalized)

        guard let dominantLanguage = recognizer.dominantLanguage else {
            return nil
        }

        switch dominantLanguage {
        case .simplifiedChinese, .traditionalChinese:
            return .chinese
        case .english:
            return .english
        case .japanese:
            return .japanese
        case .korean:
            return .korean
        case .french:
            return .french
        case .german:
            return .german
        case .russian:
            return .russian
        case .spanish:
            return .spanish
        case .italian:
            return .italian
        default:
            return nil
        }
    }

    func confidence(for text: String, matching language: AppLanguage) -> Double {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            return 0
        }

        if let heuristicConfidence = TextLanguageHeuristics.confidence(for: normalized, matching: language) {
            return heuristicConfidence
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(normalized)

        let hypotheses = recognizer.languageHypotheses(withMaximum: 5)
        return hypotheses.first(where: { hypothesisLanguage, _ in
            map(language: hypothesisLanguage) == language
        })?.value ?? 0
    }

    private func map(language: NLLanguage) -> AppLanguage? {
        switch language {
        case .simplifiedChinese, .traditionalChinese:
            return .chinese
        case .english:
            return .english
        case .japanese:
            return .japanese
        case .korean:
            return .korean
        case .french:
            return .french
        case .german:
            return .german
        case .russian:
            return .russian
        case .spanish:
            return .spanish
        case .italian:
            return .italian
        default:
            return nil
        }
    }
}

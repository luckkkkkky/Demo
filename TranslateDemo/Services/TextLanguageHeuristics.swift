import Foundation

enum TextLanguageHeuristics {
    enum Signal {
        case chineseHanOnly
        case japaneseKana
        case koreanHangul
        case latin
        case cyrillic
        case unknown
    }

    static func dominantLanguage(for text: String) -> AppLanguage? {
        switch signal(for: text) {
        case .chineseHanOnly:
            return .chinese
        case .japaneseKana:
            return .japanese
        case .koreanHangul:
            return .korean
        case .latin, .cyrillic, .unknown:
            return nil
        }
    }

    static func confidence(for text: String, matching language: AppLanguage) -> Double? {
        switch signal(for: text) {
        case .chineseHanOnly:
            return heuristicConfidence(primary: .chinese, queried: language, secondary: .japanese)
        case .japaneseKana:
            return heuristicConfidence(primary: .japanese, queried: language)
        case .koreanHangul:
            return heuristicConfidence(primary: .korean, queried: language)
        case .latin, .cyrillic, .unknown:
            return nil
        }
    }

    static func signal(for text: String) -> Signal {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            return .unknown
        }

        var hasHan = false
        var hasKana = false
        var hasHangul = false
        var hasLatin = false
        var hasCyrillic = false

        for scalar in normalized.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x309F, 0x30A0...0x30FF, 0x31F0...0x31FF:
                hasKana = true
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF, 0x20000...0x2A6DF:
                hasHan = true
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F:
                hasHangul = true
            case 0x0041...0x005A, 0x0061...0x007A, 0x00C0...0x024F:
                hasLatin = true
            case 0x0400...0x052F, 0x2DE0...0x2DFF, 0xA640...0xA69F:
                hasCyrillic = true
            default:
                continue
            }
        }

        if hasKana {
            return .japaneseKana
        }
        if hasHangul {
            return .koreanHangul
        }
        if hasHan, !hasLatin, !hasCyrillic {
            return .chineseHanOnly
        }
        if hasCyrillic, !hasLatin {
            return .cyrillic
        }
        if hasLatin {
            return .latin
        }

        return .unknown
    }

    private static func heuristicConfidence(
        primary: AppLanguage,
        queried: AppLanguage,
        secondary: AppLanguage? = nil
    ) -> Double {
        if queried == primary {
            return 0.98
        }
        if queried == secondary {
            return 0.18
        }
        return 0.02
    }
}

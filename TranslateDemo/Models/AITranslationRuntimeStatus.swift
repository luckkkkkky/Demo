import Foundation

struct AITranslationRuntimeStatus {
    let modelName: String
    let isAvailable: Bool
    let isModelInstalled: Bool
    let needsModelPreparation: Bool
    let headline: String
    let detail: String
}

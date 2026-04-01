import Foundation

struct OnlineTranslationRuntimeStatus {
    let providerName: String
    let modelName: String
    let isAvailable: Bool
    let needsAPIKey: Bool
    let headline: String
    let detail: String
}

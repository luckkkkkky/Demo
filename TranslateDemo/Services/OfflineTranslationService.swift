import Combine
import Foundation
import Translation

protocol TranslationServing: AnyObject {
    func packStatus(source: AppLanguage, target: AppLanguage) async -> OfflinePackAvailability
    func prefetchTranslation(source: AppLanguage, target: AppLanguage) async throws
    func translate(text: String, source: AppLanguage, target: AppLanguage) async throws -> String
    func cancelPendingOperations()
}

enum TranslationServiceError: LocalizedError {
    case emptyText
    case sameLanguage
    case unsupportedPair
    case busy
    case hostUnavailable
    case cancelled
    case packRequiresNetwork(source: AppLanguage, target: AppLanguage)

    var errorDescription: String? {
        switch self {
        case .emptyText:
            return "请输入要翻译的内容。"
        case .sameLanguage:
            return "源语言和目标语言相同，请切换目标语言后再试。"
        case .unsupportedPair:
            return "当前设备暂不支持这个语言组合的离线翻译。"
        case .busy:
            return "当前已有翻译任务在处理中，请稍后重试。"
        case .hostUnavailable:
            return "离线翻译组件尚未准备好，请返回对话页后重试。"
        case .cancelled:
            return "当前翻译任务已取消。"
        case let .packRequiresNetwork(source, target):
            return "\(source.displayName) -> \(target.displayName) 的离线翻译包还没有安装完成，且当前设备无网络，暂时无法使用本地翻译。请联网下载一次后再离线使用。"
        }
    }
}

@MainActor
final class OfflineTranslationService: ObservableObject, TranslationServing {
    private struct TranslationPair: Hashable {
        let source: AppLanguage
        let target: AppLanguage
    }

    @Published private(set) var configuration: TranslationSession.Configuration?

    private enum PendingOperation {
        case prepare(
            id: UUID,
            source: AppLanguage,
            target: AppLanguage,
            continuation: CheckedContinuation<Void, Error>
        )
        case translate(
            id: UUID,
            text: String,
            source: AppLanguage,
            target: AppLanguage,
            continuation: CheckedContinuation<String, Error>
        )

        var id: UUID {
            switch self {
            case let .prepare(id, _, _, _), let .translate(id, _, _, _, _):
                return id
            }
        }

        var pair: TranslationPair {
            switch self {
            case let .prepare(_, source, target, _), let .translate(_, _, source, target, _):
                return TranslationPair(source: source, target: target)
            }
        }
    }

    private let availability = LanguageAvailability()
    private let networkMonitor: NetworkReachabilityMonitoring
    private var pendingOperation: PendingOperation?
    private var isHostAttached = false
    private var activeOperationID: UUID?
    private var cancelledOperationIDs: Set<UUID> = []
    private var activeDownloadingPair: TranslationPair?

    init(networkMonitor: NetworkReachabilityMonitoring = NetworkReachabilityMonitor.shared) {
        self.networkMonitor = networkMonitor
    }

    func setHostAttached(_ attached: Bool) {
        isHostAttached = attached
    }

    func packStatus(source: AppLanguage, target: AppLanguage) async -> OfflinePackAvailability {
        if source == target {
            return .unsupported
        }

        if activeDownloadingPair == TranslationPair(source: source, target: target) {
            return .downloading
        }

        let status = await availability.status(from: source.translationLanguage, to: target.translationLanguage)
        switch status {
        case .installed:
            return .installed
        case .supported:
            return .downloadable
        case .unsupported:
            return .unsupported
        @unknown default:
            return .unknown
        }
    }

    func prefetchTranslation(source: AppLanguage, target: AppLanguage) async throws {
        guard source != target else {
            throw TranslationServiceError.sameLanguage
        }
        guard isHostAttached else {
            throw TranslationServiceError.hostUnavailable
        }

        let availabilityStatus = await availability.status(from: source.translationLanguage, to: target.translationLanguage)
        guard availabilityStatus != .unsupported else {
            throw TranslationServiceError.unsupportedPair
        }
        if availabilityStatus == .supported, !networkMonitor.isNetworkAvailable {
            throw TranslationServiceError.packRequiresNetwork(source: source, target: target)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            invalidateActiveOperation()
            let operationID = UUID()
            pendingOperation = .prepare(
                id: operationID,
                source: source,
                target: target,
                continuation: continuation
            )
            activeDownloadingPair = availabilityStatus == .supported ? TranslationPair(source: source, target: target) : nil
            configuration = invalidatedConfiguration(source: source, target: target)
        }
    }

    func translate(text: String, source: AppLanguage, target: AppLanguage) async throws -> String {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw TranslationServiceError.emptyText
        }
        guard source != target else {
            throw TranslationServiceError.sameLanguage
        }
        guard isHostAttached else {
            throw TranslationServiceError.hostUnavailable
        }

        let availabilityStatus = await availability.status(from: source.translationLanguage, to: target.translationLanguage)
        guard availabilityStatus != .unsupported else {
            throw TranslationServiceError.unsupportedPair
        }
        if availabilityStatus == .supported, !networkMonitor.isNetworkAvailable {
            throw TranslationServiceError.packRequiresNetwork(source: source, target: target)
        }

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            invalidateActiveOperation()
            let operationID = UUID()
            pendingOperation = .translate(
                id: operationID,
                text: normalized,
                source: source,
                target: target,
                continuation: continuation
            )
            activeDownloadingPair = availabilityStatus == .supported ? TranslationPair(source: source, target: target) : nil
            configuration = invalidatedConfiguration(source: source, target: target)
        }
    }

    func cancelPendingOperations() {
        invalidateActiveOperation()
    }

    func performPendingOperation(using session: TranslationSession) async {
        guard let pendingOperation else {
            return
        }

        self.pendingOperation = nil
        activeOperationID = pendingOperation.id

        defer {
            activeOperationID = nil
            activeDownloadingPair = nil
            configuration = nil
        }

        do {
            try throwIfCancelled(operationID: pendingOperation.id)

            if !(await session.isReady) {
                try await session.prepareTranslation()
            }

            try throwIfCancelled(operationID: pendingOperation.id)

            switch pendingOperation {
            case let .prepare(_, _, _, continuation):
                continuation.resume()
            case let .translate(_, text, _, _, continuation):
                let response = try await session.translate(text)
                continuation.resume(returning: response.targetText)
            }
        } catch {
            let mappedError = mapTranslationError(error)

            switch pendingOperation {
            case let .prepare(_, _, _, continuation):
                continuation.resume(throwing: mappedError)
            case let .translate(_, _, _, _, continuation):
                continuation.resume(throwing: mappedError)
            }
        }
    }

    private func invalidatedConfiguration(source: AppLanguage, target: AppLanguage) -> TranslationSession.Configuration {
        var configuration = TranslationSession.Configuration(
            source: source.translationLanguage,
            target: target.translationLanguage
        )
        configuration.invalidate()
        return configuration
    }

    private func mapTranslationError(_ error: Error) -> Error {
        if let error = error as? TranslationServiceError {
            return error
        }

        if error is CancellationError {
            return TranslationServiceError.cancelled
        }

        if TranslationError.unsupportedSourceLanguage ~= error ||
            TranslationError.unsupportedTargetLanguage ~= error ||
            TranslationError.unsupportedLanguagePairing ~= error {
            return TranslationServiceError.unsupportedPair
        }

        if TranslationError.notInstalled ~= error {
            return NSError(
                domain: "OfflineTranslationService",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "离线翻译包还未安装完成，请在系统下载提示完成后再重试。"]
            )
        }

        if TranslationError.unableToIdentifyLanguage ~= error {
            return NSError(
                domain: "OfflineTranslationService",
                code: 1002,
                userInfo: [NSLocalizedDescriptionKey: "系统无法识别这段内容的语言，请换一种表达再试。"]
            )
        }

        return error
    }

    private func invalidateActiveOperation() {
        if let pendingOperation {
            cancelledOperationIDs.insert(pendingOperation.id)

            switch pendingOperation {
            case let .prepare(_, _, _, continuation):
                continuation.resume(throwing: TranslationServiceError.cancelled)
            case let .translate(_, _, _, _, continuation):
                continuation.resume(throwing: TranslationServiceError.cancelled)
            }

            self.pendingOperation = nil
        }

        if let activeOperationID {
            cancelledOperationIDs.insert(activeOperationID)
        }

        activeDownloadingPair = nil
        configuration = nil
    }

    private func throwIfCancelled(operationID: UUID) throws {
        if cancelledOperationIDs.remove(operationID) != nil || Task.isCancelled {
            throw TranslationServiceError.cancelled
        }
    }
}

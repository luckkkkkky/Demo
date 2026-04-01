import Foundation

final class ConversationStore {
    private enum DefaultsKey {
        static let targetLanguage = "conversation.targetLanguage"
        static let recentSourceLanguage = "conversation.recentSourceLanguage"
    }

    private let fileManager: FileManager
    private let defaults: UserDefaults
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let baseDirectoryURL: URL
    private let messagesURL: URL

    init(
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard,
        baseDirectoryURL: URL? = nil,
        storageFolderName: String = "TranslateDemo",
        messagesFileName: String = "messages.json"
    ) {
        self.fileManager = fileManager
        self.defaults = defaults

        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let baseDirectoryURL {
            self.baseDirectoryURL = baseDirectoryURL
        } else {
            let appSupportDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.baseDirectoryURL = appSupportDirectory.appendingPathComponent(storageFolderName, isDirectory: true)
        }
        messagesURL = self.baseDirectoryURL.appendingPathComponent(messagesFileName)

        ensureDirectories()
    }

    func loadMessages() -> [ChatMessage] {
        ensureDirectories()

        guard fileManager.fileExists(atPath: messagesURL.path) else {
            return []
        }

        do {
            let data = try Data(contentsOf: messagesURL)
            return try decoder.decode([ChatMessage].self, from: data)
        } catch {
            return []
        }
    }

    func saveMessages(_ messages: [ChatMessage]) {
        ensureDirectories()

        do {
            let data = try encoder.encode(messages)
            try data.write(to: messagesURL, options: .atomic)
        } catch {
            assertionFailure("Failed to save messages: \(error.localizedDescription)")
        }
    }

    func loadTargetLanguage() -> AppLanguage {
        guard
            let rawValue = defaults.string(forKey: DefaultsKey.targetLanguage),
            let language = AppLanguage(rawValue: rawValue)
        else {
            return .defaultTarget
        }

        return language
    }

    func saveTargetLanguage(_ language: AppLanguage) {
        defaults.set(language.rawValue, forKey: DefaultsKey.targetLanguage)
    }

    func loadRecentSourceLanguage() -> AppLanguage? {
        guard
            let rawValue = defaults.string(forKey: DefaultsKey.recentSourceLanguage),
            let language = AppLanguage(rawValue: rawValue)
        else {
            return nil
        }

        return language
    }

    func saveRecentSourceLanguage(_ language: AppLanguage?) {
        defaults.set(language?.rawValue, forKey: DefaultsKey.recentSourceLanguage)
    }

    func recordingsDirectoryURL() -> URL {
        ensureDirectories()
        return baseDirectoryURL.appendingPathComponent("Recordings", isDirectory: true)
    }

    private func ensureDirectories() {
        do {
            try fileManager.createDirectory(at: baseDirectoryURL, withIntermediateDirectories: true)
            try fileManager.createDirectory(
                at: baseDirectoryURL.appendingPathComponent("Recordings", isDirectory: true),
                withIntermediateDirectories: true
            )
        } catch {
            assertionFailure("Failed to create local storage directories: \(error.localizedDescription)")
        }
    }
}

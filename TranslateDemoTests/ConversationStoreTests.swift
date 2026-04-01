import XCTest
@testable import TranslateDemo

final class ConversationStoreTests: XCTestCase {
    private var temporaryDirectories: [URL] = []
    private var suiteNames: [String] = []

    override func tearDown() {
        let fileManager = FileManager.default

        for directory in temporaryDirectories {
            try? fileManager.removeItem(at: directory)
        }

        for suiteName in suiteNames {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }

        temporaryDirectories.removeAll()
        suiteNames.removeAll()
        super.tearDown()
    }

    func testSaveAndLoadMessagesRoundTrips() {
        let store = makeStore()
        let message = ChatMessage(
            id: UUID(),
            sourceText: "Hello",
            translatedText: "你好",
            sourceLanguage: .english,
            targetLanguage: .chinese,
            inputMode: .keyboard,
            createdAt: Date(timeIntervalSince1970: 1_234),
            state: .completed,
            errorMessage: nil,
            audioFileName: nil
        )

        store.saveMessages([message])

        XCTAssertEqual(store.loadMessages(), [message])
    }

    func testLoadMessagesReturnsEmptyForCorruptedFile() throws {
        let baseDirectory = makeTemporaryDirectory()
        let store = makeStore(baseDirectoryURL: baseDirectory)
        let messagesURL = baseDirectory.appendingPathComponent("messages.json")

        try Data("not-json".utf8).write(to: messagesURL, options: .atomic)

        XCTAssertEqual(store.loadMessages(), [])
    }

    func testLanguagePreferencesPersist() {
        let store = makeStore()

        store.saveTargetLanguage(.japanese)
        store.saveRecentSourceLanguage(.german)

        XCTAssertEqual(store.loadTargetLanguage(), .japanese)
        XCTAssertEqual(store.loadRecentSourceLanguage(), .german)
    }

    func testRecordingsDirectoryExists() {
        let baseDirectory = makeTemporaryDirectory()
        let store = makeStore(baseDirectoryURL: baseDirectory)
        let recordingsDirectory = store.recordingsDirectoryURL()

        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: recordingsDirectory.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    private func makeStore(baseDirectoryURL: URL? = nil) -> ConversationStore {
        let suiteName = "ConversationStoreTests.\(UUID().uuidString)"
        suiteNames.append(suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let directory = baseDirectoryURL ?? makeTemporaryDirectory()
        return ConversationStore(defaults: defaults, baseDirectoryURL: directory)
    }

    private func makeTemporaryDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        temporaryDirectories.append(directory)
        return directory
    }
}

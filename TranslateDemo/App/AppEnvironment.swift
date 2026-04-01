import Foundation
import UIKit

@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    private let launchConfiguration: AppLaunchConfiguration
    let conversationStore: ConversationStore
    let aiConversationStore: ConversationStore
    let onlineConversationStore: ConversationStore
    let aiDefaults: UserDefaults
    let onlineDefaults: UserDefaults
    let languageDetector: LanguageDetecting
    let translationService: OfflineTranslationService
    let aiTranslationService: AITranslationServing
    let onlineTranslationService: OnlineTranslationServing
    let audioRecordingService: AudioRecordingService
    let speechService: SpeechTranscribing

    private init() {
        launchConfiguration = AppLaunchConfiguration.current

        if launchConfiguration.isUITesting {
            let defaultsSuiteName = "TranslateDemo.UITests.\(UUID().uuidString)"
            aiDefaults = UserDefaults(suiteName: defaultsSuiteName) ?? .standard

            let baseDirectoryURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("TranslateDemoUITests", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)

            conversationStore = ConversationStore(
                defaults: aiDefaults,
                baseDirectoryURL: baseDirectoryURL.appendingPathComponent("Local", isDirectory: true)
            )
            aiConversationStore = ConversationStore(
                defaults: aiDefaults,
                baseDirectoryURL: baseDirectoryURL.appendingPathComponent("AI", isDirectory: true),
                storageFolderName: "TranslateDemoAI"
            )
            onlineDefaults = UserDefaults(suiteName: "\(defaultsSuiteName).Online") ?? .standard
            onlineConversationStore = ConversationStore(
                defaults: onlineDefaults,
                baseDirectoryURL: baseDirectoryURL.appendingPathComponent("Online", isDirectory: true),
                storageFolderName: "TranslateDemoOnline"
            )
            languageDetector = UITestLanguageDetectionService()
            translationService = OfflineTranslationService()

            let scenario = launchConfiguration.uiTestScenario ?? .aiTranslationSuccess
            aiTranslationService = UITestAITranslationService(scenario: scenario)
            onlineTranslationService = UITestOnlineTranslationService()

            audioRecordingService = AudioRecordingService(
                baseDirectoryURL: baseDirectoryURL.appendingPathComponent("Recordings", isDirectory: true)
            )
            speechService = UITestSpeechTranscriptionService()
        } else {
            conversationStore = ConversationStore()
            aiDefaults = UserDefaults(suiteName: "TranslateDemo.AI") ?? .standard
            aiConversationStore = ConversationStore(defaults: aiDefaults, storageFolderName: "TranslateDemoAI")
            onlineDefaults = UserDefaults(suiteName: "TranslateDemo.Online") ?? .standard
            onlineConversationStore = ConversationStore(defaults: onlineDefaults, storageFolderName: "TranslateDemoOnline")
            languageDetector = NaturalLanguageDetectionService()
            translationService = OfflineTranslationService()
            let aiModelStore = LocalAIModelStore(defaults: aiDefaults)
            aiTranslationService = QwenAITranslationService(
                modelStore: aiModelStore,
                runtime: LlamaCPPTextGenerationRuntime()
            )
            let deepSeekConfigurationStore = DeepSeekConfigurationStore(defaults: onlineDefaults)
            onlineTranslationService = DeepSeekOnlineTranslationService(
                configurationStore: deepSeekConfigurationStore
            )
            audioRecordingService = AudioRecordingService()
            speechService = OfflineSpeechTranscriptionService(
                recorder: audioRecordingService,
                detector: languageDetector
            )
        }
    }

    func makeRootViewController() -> UITabBarController {
        let localViewModel = ConversationViewModel(
            store: conversationStore,
            detector: languageDetector,
            translationService: translationService,
            speechService: speechService
        )
        let localController = ConversationViewController(
            viewModel: localViewModel,
            translationService: translationService
        )
        let localNavigationController = UINavigationController(rootViewController: localController)
        localNavigationController.navigationBar.prefersLargeTitles = false
        localNavigationController.tabBarItem = UITabBarItem(
            title: "本地翻译",
            image: UIImage(systemName: "bubble.left.and.bubble.right.fill"),
            tag: 0
        )

        let aiViewModel = AITranslationViewModel(
            store: aiConversationStore,
            detector: languageDetector,
            aiTranslationService: aiTranslationService,
            speechService: speechService
        )
        let aiController = AITranslationViewController(viewModel: aiViewModel)
        let aiNavigationController = UINavigationController(rootViewController: aiController)
        aiNavigationController.navigationBar.prefersLargeTitles = false
        aiNavigationController.tabBarItem = UITabBarItem(
            title: "AI 翻译",
            image: UIImage(systemName: "sparkles.rectangle.stack.fill"),
            tag: 1
        )

        let onlineViewModel = OnlineTranslationViewModel(
            store: onlineConversationStore,
            detector: languageDetector,
            onlineTranslationService: onlineTranslationService,
            speechService: speechService
        )
        let onlineController = OnlineTranslationViewController(viewModel: onlineViewModel)
        let onlineNavigationController = UINavigationController(rootViewController: onlineController)
        onlineNavigationController.navigationBar.prefersLargeTitles = false
        onlineNavigationController.tabBarItem = UITabBarItem(
            title: "在线翻译",
            image: UIImage(systemName: "network"),
            tag: 2
        )

        let tabBarController = UITabBarController()
        tabBarController.setViewControllers(
            [localNavigationController, aiNavigationController, onlineNavigationController],
            animated: false
        )
        localNavigationController.tabBarItem.accessibilityIdentifier = "tab.local"
        aiNavigationController.tabBarItem.accessibilityIdentifier = "tab.ai"
        onlineNavigationController.tabBarItem.accessibilityIdentifier = "tab.online"
        switch launchConfiguration.selectedRootTab {
        case .local:
            tabBarController.selectedIndex = 0
        case .ai:
            tabBarController.selectedIndex = 1
        case .online:
            tabBarController.selectedIndex = 2
        }
        return tabBarController
    }
}

import Foundation

enum RootTabSelection {
    case local
    case ai
    case online
}

enum UITestScenario: String {
    case aiModelMissing = "ai-model-missing"
    case aiDownloadFailure = "ai-download-failure"
    case aiTranslationSuccess = "ai-translation-success"
    case aiTranslationFailure = "ai-translation-failure"
    case aiRuntimeUnavailable = "ai-runtime-unavailable"
}

struct AppLaunchConfiguration {
    let isUITesting: Bool
    let selectedRootTab: RootTabSelection
    let uiTestScenario: UITestScenario?

    var shouldUseBlankUnitTestRootController: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil && !isUITesting
    }

    static var current: AppLaunchConfiguration {
        let arguments = ProcessInfo.processInfo.arguments
        let isUITesting = arguments.contains("-ui-testing")

        let selectedRootTab: RootTabSelection
        if arguments.contains("-ui-testing-open-ai-tab") {
            selectedRootTab = .ai
        } else if arguments.contains("-ui-testing-open-online-tab") {
            selectedRootTab = .online
        } else {
            selectedRootTab = .local
        }

        let uiTestScenario: UITestScenario?
        if let scenarioFlagIndex = arguments.firstIndex(of: "-ui-testing-scenario"),
           arguments.indices.contains(scenarioFlagIndex + 1) {
            uiTestScenario = UITestScenario(rawValue: arguments[scenarioFlagIndex + 1])
        } else {
            uiTestScenario = nil
        }

        return AppLaunchConfiguration(
            isUITesting: isUITesting,
            selectedRootTab: selectedRootTab,
            uiTestScenario: uiTestScenario
        )
    }
}

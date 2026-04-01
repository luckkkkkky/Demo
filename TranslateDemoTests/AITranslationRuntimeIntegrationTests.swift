import XCTest
@testable import TranslateDemo

final class AITranslationRuntimeIntegrationTests: XCTestCase {
    func testInspectRealRuntimeForCompactChineseToEnglish() async throws {
        #if canImport(llama)
        let sourceText = "测试"
        let modelURL = URL(fileURLWithPath: "/Users/zhangrong/Desktop/workfiles/TranslateDemo/TranslateDemo/PrebuiltModels/\(QwenLocalModels.recommended.fileName)")
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw XCTSkip("本地模型文件不存在，跳过真实运行时检查。")
        }

        let runtime = LlamaCPPTextGenerationRuntime()
        let prompts = [
            """
            你是专业翻译引擎。
            请把最后一段中文翻译成英语。
            只输出 <translation>译文</translation>。

            \(sourceText)
            """,
            """
            You are a precise translation engine.
            Translate the final input from Chinese to English.
            Output only the translation wrapped in <translation> and </translation>.

            \(sourceText)
            """
        ]

        for (index, prompt) in prompts.enumerated() {
            let output = try await runtime.generate(
                prompt: prompt,
                modelURL: modelURL,
                maxNewTokens: 24,
                preferSingleLineOutput: true,
                applyChatTemplate: true
            )
            print("PROMPT_\(index + 1)=\(prompt.replacingOccurrences(of: "\n", with: "\\n"))")
            print("OUTPUT_\(index + 1)=\(output)")
        }
        #else
        throw XCTSkip("当前测试环境未集成 llama runtime。")
        #endif
    }

    @MainActor
    func testInspectRealServiceForSceneryPhrases() async throws {
        #if canImport(llama)
        let modelDirectoryURL = URL(
            fileURLWithPath: "/Users/zhangrong/Desktop/workfiles/TranslateDemo/TranslateDemo/PrebuiltModels",
            isDirectory: true
        )
        let modelURL = modelDirectoryURL.appendingPathComponent(QwenLocalModels.recommended.fileName)
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw XCTSkip("本地模型文件不存在，跳过真实运行时检查。")
        }

        let suiteName = "AITranslationRuntimeIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let modelStore = LocalAIModelStore(
            defaults: defaults,
            bundle: .main,
            baseDirectoryURL: modelDirectoryURL
        )
        let service = QwenAITranslationService(
            modelStore: modelStore,
            runtime: LlamaCPPTextGenerationRuntime()
        )

        for sourceText in ["看看风景", "看看风景呢"] {
            do {
                let output = try await service.translate(
                    text: sourceText,
                    source: .chinese,
                    target: .english
                )
                print("SERVICE_OUTPUT_\(sourceText)=\(output)")
            } catch {
                print("SERVICE_ERROR_\(sourceText)=\(error.localizedDescription)")
            }
        }
        #else
        throw XCTSkip("当前测试环境未集成 llama runtime。")
        #endif
    }
}

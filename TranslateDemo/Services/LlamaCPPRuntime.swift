import Foundation

#if canImport(llama)
import llama

actor LlamaCPPTextGenerationRuntime: LocalAITextGenerationRuntime {
    let runtimeName = "llama.cpp"
    let isRuntimeAvailable = true
    let runtimeBuildNumber: Int? = 7472

    private var loadedModelPath: String?
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var vocabulary: OpaquePointer?

    init() {
        llama_backend_init()
    }

    deinit {
        if let context {
            llama_free(context)
        }
        if let model {
            llama_model_free(model)
        }
        llama_backend_free()
    }

    func generate(prompt: String, modelURL: URL, maxNewTokens: Int) async throws -> String {
        try await generate(
            prompt: prompt,
            modelURL: modelURL,
            maxNewTokens: maxNewTokens,
            preferSingleLineOutput: false,
            applyChatTemplate: false
        )
    }

    func generate(
        prompt: String,
        modelURL: URL,
        maxNewTokens: Int,
        preferSingleLineOutput: Bool,
        applyChatTemplate: Bool
    ) async throws -> String {
        try Task.checkCancellation()
        try loadModelIfNeeded(from: modelURL)

        guard let model, let vocabulary else {
            throw AITranslationError.generationFailed
        }
        try rebuildContext(using: model)
        try Task.checkCancellation()
        guard let context else {
            throw AITranslationError.generationFailed
        }

        let formattedPrompt = try applyChatTemplate ? formatChatPrompt(prompt, model: model) : prompt
        let promptTokens = try tokenize(formattedPrompt, vocabulary: vocabulary)
        try decode(promptTokens, in: context)

        guard let sampler = makeSampler(
            preferSingleLineOutput: preferSingleLineOutput,
            maxNewTokens: maxNewTokens
        ) else {
            throw AITranslationError.generationFailed
        }
        defer {
            llama_sampler_free(sampler)
        }

        var generated = ""
        for _ in 0 ..< maxNewTokens {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocabulary, token) {
                break
            }

            let piece = tokenString(token, vocabulary: vocabulary)
            if preferSingleLineOutput,
               piece.contains("\n"),
               !generated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                break
            }

            generated += piece
            try decode([token], in: context)

            if preferSingleLineOutput, generated.contains("\n") {
                generated = String(generated.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
                break
            }
        }

        return generated
    }

    private func formatChatPrompt(_ prompt: String, model: OpaquePointer) throws -> String {
        guard let templatePointer = llama_model_chat_template(model, nil) else {
            return prompt
        }

        var message = llama_chat_message(role: nil, content: nil)
        let formattedLength = prompt.withCString { promptPointer in
            "user".withCString { rolePointer in
                message = llama_chat_message(role: rolePointer, content: promptPointer)
                return llama_chat_apply_template(templatePointer, &message, 1, true, nil, 0)
            }
        }

        guard formattedLength > 0 else {
            throw AITranslationError.generationFailed
        }

        let bufferLength = Int(formattedLength) + 1
        var buffer = Array(repeating: CChar(0), count: bufferLength)
        let writtenLength = prompt.withCString { promptPointer in
            "user".withCString { rolePointer in
                message = llama_chat_message(role: rolePointer, content: promptPointer)
                return llama_chat_apply_template(
                    templatePointer,
                    &message,
                    1,
                    true,
                    &buffer,
                    Int32(buffer.count)
                )
            }
        }

        guard writtenLength > 0 else {
            throw AITranslationError.generationFailed
        }

        return String(cString: buffer)
    }

    private func loadModelIfNeeded(from modelURL: URL) throws {
        if loadedModelPath == modelURL.path, model != nil, vocabulary != nil {
            return
        }

        if let context {
            llama_free(context)
            self.context = nil
        }
        if let model {
            llama_model_free(model)
            self.model = nil
        }

        var modelParameters = llama_model_default_params()
        modelParameters.n_gpu_layers = 0

        let loadedModel = modelURL.path.withCString { path in
            llama_model_load_from_file(path, modelParameters)
        }
        guard let loadedModel else {
            throw AITranslationError.generationFailed
        }

        var contextParameters = llama_context_default_params()
        contextParameters.n_ctx = 4096
        contextParameters.n_batch = 512
        contextParameters.n_threads = Int32(max(ProcessInfo.processInfo.processorCount - 1, 1))

        guard let loadedContext = llama_init_from_model(loadedModel, contextParameters) else {
            llama_model_free(loadedModel)
            throw AITranslationError.generationFailed
        }

        model = loadedModel
        vocabulary = llama_model_get_vocab(loadedModel)
        loadedModelPath = modelURL.path
        context = loadedContext
    }

    private func rebuildContext(using model: OpaquePointer) throws {
        if let context {
            llama_free(context)
            self.context = nil
        }

        var contextParameters = llama_context_default_params()
        contextParameters.n_ctx = 4096
        contextParameters.n_batch = 512
        contextParameters.n_threads = Int32(max(ProcessInfo.processInfo.processorCount - 1, 1))

        guard let loadedContext = llama_init_from_model(model, contextParameters) else {
            throw AITranslationError.generationFailed
        }

        context = loadedContext
    }

    private func tokenize(_ text: String, vocabulary: OpaquePointer) throws -> [llama_token] {
        let initialCapacity = Int32(max(text.utf8.count + 16, 128))
        var tokens = Array(repeating: llama_token(), count: Int(initialCapacity))
        let tokenCount = text.withCString { pointer in
            llama_tokenize(vocabulary, pointer, Int32(strlen(pointer)), &tokens, initialCapacity, true, true)
        }

        if tokenCount >= 0 {
            return Array(tokens.prefix(Int(tokenCount)))
        }

        let requiredCapacity = Int(-tokenCount)
        tokens = Array(repeating: llama_token(), count: requiredCapacity)
        let finalCount = text.withCString { pointer in
            llama_tokenize(vocabulary, pointer, Int32(strlen(pointer)), &tokens, Int32(requiredCapacity), true, true)
        }

        guard finalCount >= 0 else {
            throw AITranslationError.generationFailed
        }

        return Array(tokens.prefix(Int(finalCount)))
    }

    private func decode(_ tokens: [llama_token], in context: OpaquePointer) throws {
        var localTokens = tokens
        let batch = llama_batch_get_one(&localTokens, Int32(localTokens.count))
        guard llama_decode(context, batch) == 0 else {
            throw AITranslationError.generationFailed
        }
    }

    private func makeSampler(
        preferSingleLineOutput: Bool,
        maxNewTokens: Int
    ) -> UnsafeMutablePointer<llama_sampler>? {
        let params = llama_sampler_chain_default_params()
        guard let chain = llama_sampler_chain_init(params) else {
            return nil
        }

        if preferSingleLineOutput, maxNewTokens <= 24 {
            llama_sampler_chain_add(chain, llama_sampler_init_penalties(-1, 1.03, 0, 0))
            llama_sampler_chain_add(chain, llama_sampler_init_greedy())
            return chain
        }

        llama_sampler_chain_add(chain, llama_sampler_init_top_k(20))
        llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.6, 1))
        llama_sampler_chain_add(chain, llama_sampler_init_penalties(-1, 1.05, 0, 0))
        llama_sampler_chain_add(chain, llama_sampler_init_temp(preferSingleLineOutput ? 0.3 : 0.7))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(0))

        return chain
    }

    private func tokenString(_ token: llama_token, vocabulary: OpaquePointer) -> String {
        var buffer = Array(repeating: CChar(0), count: 256)
        let length = llama_token_to_piece(vocabulary, token, &buffer, Int32(buffer.count), 0, false)

        if length > 0 {
            return String(cString: buffer)
        }

        let required = max(Int(-length), 512)
        buffer = Array(repeating: CChar(0), count: required)
        let resizedLength = llama_token_to_piece(vocabulary, token, &buffer, Int32(required), 0, false)
        guard resizedLength > 0 else {
            return ""
        }
        return String(cString: buffer)
    }
}

#else

final class LlamaCPPTextGenerationRuntime: LocalAITextGenerationRuntime {
    let runtimeName = "llama.cpp"
    let isRuntimeAvailable = false
    let runtimeBuildNumber: Int? = nil

    func generate(
        prompt: String,
        modelURL: URL,
        maxNewTokens: Int,
        preferSingleLineOutput: Bool,
        applyChatTemplate: Bool
    ) async throws -> String {
        throw AITranslationError.runtimeUnavailable(runtimeName: runtimeName)
    }
}

#endif

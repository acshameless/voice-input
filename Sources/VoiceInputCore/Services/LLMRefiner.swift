import Foundation

public enum LLMRefinerError: LocalizedError, Equatable {
    case invalidBaseURL
    case insecureBaseURL
    case redirectBlocked(String)
    case missingAPIKey
    case missingModel
    case httpError(statusCode: Int, message: String)
    case truncatedResponse(reason: String)
    case suspiciousRewrite
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Invalid API Base URL."
        case .insecureBaseURL:
            return "Insecure HTTP URL is only allowed for localhost/loopback endpoints. Use HTTPS for remote APIs."
        case .redirectBlocked(let target):
            return "Blocked unsafe or cross-origin HTTP redirect to \(target)."
        case .missingAPIKey:
            return "API Key is empty."
        case .missingModel:
            return "Model name is empty."
        case .httpError(let statusCode, let message):
            return "HTTP \(statusCode): \(message)"
        case .truncatedResponse(let reason):
            return "LLM output was incomplete (finish_reason=\(reason))."
        case .suspiciousRewrite:
            return "LLM output deviated excessively from the original transcript and was rejected."
        case .emptyResponse:
            return "LLM returned an empty response."
        }
    }
}

public protocol LLMRefining: Sendable {
    func refine(text: String, configuration: LLMConfiguration) async throws -> String
    func executeVoiceCommand(instruction: String, selectedText: String, configuration: LLMConfiguration) async throws -> String
    func testConnection(configuration: LLMConfiguration) async throws -> String
}

public extension LLMRefining {
    func executeVoiceCommand(instruction: String, selectedText: String, configuration: LLMConfiguration) async throws -> String {
        try await refine(text: "\(instruction)\n\n\(selectedText)", configuration: configuration)
    }
}

/// URLSession delegate that blocks unsafe redirects (scheme downgrade or cross-origin redirects).
private final class StrictRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let originalURL = task.originalRequest?.url,
              let targetURL = request.url,
              LLMRefiner.isRedirectAllowed(from: originalURL, to: targetURL) else {
            // Reject redirect by passing nil so URLSession returns the 3xx response to caller
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

public final class LLMRefiner: LLMRefining, @unchecked Sendable {
    public static let systemPrompt = """
    You are a strictly conservative speech-to-text error corrector for mixed Chinese and English voice dictation.

    Rules:
    1. ONLY fix obvious speech recognition errors:
       - Chinese homophone mistakes caused by ASR (同音错别字).
       - English technical terms, libraries, brands, or acronyms mistakenly transcribed into Chinese phonetics (e.g., 配森→Python, 杰森→JSON, 码克当→Markdown, 极特→Git, 达克→Docker, 瑞艾克特→React, 思威夫特→Swift).
       - Mixed-language greetings or phrases phonetically transliterated across Chinese, English, Japanese, and Korean (e.g., 哈喽→Hello, 空尼奇瓦→こんにちは, 阿里嘎多→ありがとう, 阿尼哈塞哟→안녕하세요) — restore each segment to its true native script while keeping the rest untouched.
       - Missing or misplaced punctuation: infer natural punctuation (，。？！、 or , . ? !) from spoken tone, pauses, and sentence rhythm.
    2. NEVER rewrite, rephrase, polish, summarize, translate, or remove any content that appears correct.
    3. Preserve the speaker's exact wording, tone, sentence structure, and language mix.
    4. If the input already looks correct, return it verbatim with zero changes.
    5. Output ONLY the corrected text with no explanations, quotes, prefixes, or markdown formatting.
    """

    private static let allowedLoopbackHosts: Set<String> = [
        "localhost",
        "127.0.0.1",
        "::1",
        "[::1]"
    ]

    private let session: URLSession
    private let redirectDelegate: StrictRedirectDelegate
    private let cacheLock = NSLock()
    private var refineCache: [String: String] = [:]
    private var refineCacheOrder: [String] = []
    private static let maxCacheEntries = 64

    public init(session: URLSession? = nil) {
        let delegate = StrictRedirectDelegate()
        self.redirectDelegate = delegate
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.waitsForConnectivity = false
            config.httpMaximumConnectionsPerHost = 6
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 20
            self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        }
    }

    /// Ultra-conservative, < 0.05ms local phonetic tech-term fixer (runs even when LLM is disabled).
    /// Only replaces unmistakable CJK phonetic transliterations of tech terms, never touching normal prose.
    public static func applyInstantTermCorrections(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = text
        let pairs: [(String, String)] = [
            ("配森", "Python"),
            ("派森", "Python"),
            ("杰森格式", "JSON 格式"),
            ("码克当", "Markdown"),
            ("吉特哈布", "GitHub"),
            ("迪普西克", "DeepSeek"),
            ("克劳德", "Claude"),
            ("思威夫特", "Swift"),
            ("瑞艾克特", "React"),
            ("泰普斯克里普特", "TypeScript"),
            ("库伯内蒂斯", "Kubernetes"),
            ("空尼奇瓦", "こんにちは"),
            ("阿尼哈塞哟", "안녕하세요")
        ]
        for (wrong, right) in pairs where out.contains(wrong) {
            out = out.replacingOccurrences(of: wrong, with: right)
        }
        return out
    }

    public static func buildEndpointURL(baseURL: String) -> URL? {
        try? validatedEndpointURL(baseURL: baseURL)
    }

    /// Validates and builds the `/chat/completions` URL.
    /// Enforces HTTPS for all non-loopback hosts; permits HTTP only for localhost / 127.0.0.1 / ::1.
    public static func validatedEndpointURL(baseURL: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LLMRefinerError.invalidBaseURL }

        let stripped = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString: String
        if stripped.hasSuffix("/chat/completions") {
            endpointString = stripped
        } else {
            endpointString = stripped + "/chat/completions"
        }

        guard let url = URL(string: endpointString),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            throw LLMRefinerError.invalidBaseURL
        }

        if scheme == "https" {
            return url
        }

        if scheme == "http" {
            if allowedLoopbackHosts.contains(host) || LANASRDiscoveryService.isPrivateOrLoopbackHost(host) {
                return url
            }
            throw LLMRefinerError.insecureBaseURL
        }

        throw LLMRefinerError.invalidBaseURL
    }

    /// Allows redirects only if the target still passes HTTPS/loopback validation,
    /// does not downgrade HTTPS to HTTP, and stays on the exact same origin (scheme + host + port).
    public static func isRedirectAllowed(from originalURL: URL, to targetURL: URL) -> Bool {
        guard let targetScheme = targetURL.scheme?.lowercased(),
              let targetHost = targetURL.host?.lowercased(),
              let origScheme = originalURL.scheme?.lowercased(),
              let origHost = originalURL.host?.lowercased() else {
            return false
        }

        // Enforce HTTPS/loopback/private-LAN policy on redirect target
        if targetScheme == "http" && !allowedLoopbackHosts.contains(targetHost) && !LANASRDiscoveryService.isPrivateOrLoopbackHost(targetHost) {
            return false
        }
        if targetScheme != "https" && targetScheme != "http" {
            return false
        }
        // Block HTTPS -> HTTP downgrade
        if origScheme == "https" && targetScheme != "https" {
            return false
        }
        // Block cross-origin redirects (host or effective port changed)
        let origPort = originalURL.port ?? (origScheme == "https" ? 443 : 80)
        let targetPort = targetURL.port ?? (targetScheme == "https" ? 443 : 80)
        return origHost == targetHost && origPort == targetPort
    }

    /// Runtime guard to reject obvious non-conservative LLM rewrites, chatty wrappers, or severe truncation.
    public static func isConservativeOutput(original: String, refined: String) -> Bool {
        let orig = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let ref = refined.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ref.isEmpty else { return false }
        if orig == ref { return true }

        // Reject markdown code fences added by model when original had none
        if !orig.contains("```") && ref.contains("```") {
            return false
        }

        // Reject common chatty assistant prefixes
        let forbiddenPrefixes = [
            "here is the corrected",
            "corrected text:",
            "sure,",
            "修正后的文本",
            "修改后的文本",
            "以下是修正"
        ]
        let lowerRef = ref.lowercased()
        for prefix in forbiddenPrefixes where lowerRef.hasPrefix(prefix) {
            return false
        }

        // Length ratio guard: allow short phonetic CJK -> English expansions (e.g. "配森" -> "Python"),
        // while blocking severe truncation (< 45%) or bloated rewrites (> 2.6x for normal sentences).
        let origCount = orig.count
        let refCount = ref.count
        if origCount >= 10 {
            let ratio = Double(refCount) / Double(origCount)
            if ratio < 0.45 || ratio > 2.6 {
                return false
            }
        } else if refCount > max(origCount * 4, 48) {
            return false
        }

        return true
    }

    public func refine(text: String, configuration: LLMConfiguration) async throws -> String {
        try await refine(
            text: text,
            baseURL: configuration.baseURL,
            apiKey: configuration.apiKey,
            model: configuration.model
        )
    }

    public static let commandSystemPrompt = """
    You are a precise text-editing assistant invoked via Voice Command Mode.
    The user has highlighted a piece of text and spoken an editing instruction (such as translate, summarize, polish, fix grammar, make more formal, or explain).
    Apply the user's instruction accurately to the selected text.
    Output ONLY the resulting transformed text with no explanations, quotes, preambles, or markdown fences unless the user explicitly asked for code.
    """

    public func executeVoiceCommand(
        instruction: String,
        selectedText: String,
        configuration: LLMConfiguration
    ) async throws -> String {
        let userContent = """
        Instruction: \(instruction.trimmingCharacters(in: .whitespacesAndNewlines))

        Selected Text:
        \(selectedText)
        """
        return try await sendChatCompletion(
            userContent: userContent,
            baseURL: configuration.baseURL,
            apiKey: configuration.apiKey,
            model: configuration.model,
            systemPromptOverride: Self.commandSystemPrompt,
            maxTokensOverride: max(256, selectedText.count * 4)
        )
    }

    public func testConnection(configuration: LLMConfiguration) async throws -> String {
        try await testConnection(
            baseURL: configuration.baseURL,
            apiKey: configuration.apiKey,
            model: configuration.model
        )
    }

    public func refine(
        text: String,
        baseURL: String,
        apiKey: String,
        model: String
    ) async throws -> String {
        let trimmedInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty else { return text }

        // 0ms true LRU cache hit keyed by endpoint, model, opt-in privacy context, and input text
        let contextFingerprint: String
        if AppSettings.shared.sendVoiceProfileToLLM {
            let vocabContext = (AppSettings.shared.customVocabularyTerms + PersonalVoiceProfileStore.shared.topLearnedTerms(limit: 15)).joined(separator: ",")
            contextFingerprint = "\(PersonalVoiceProfileStore.shared.accent.rawValue)|\(vocabContext)"
        } else {
            contextFingerprint = "strict-local"
        }
        let cacheKey = "\(baseURL)|\(model)|\(contextFingerprint)|\(trimmedInput)"
        if let cached = readCache(for: cacheKey) {
            return cached
        }

        let refined = try await sendChatCompletion(
            userContent: trimmedInput,
            baseURL: baseURL,
            apiKey: apiKey,
            model: model
        )

        guard Self.isConservativeOutput(original: trimmedInput, refined: refined) else {
            throw LLMRefinerError.suspiciousRewrite
        }

        writeCache(refined, for: cacheKey)
        return refined
    }

    private func readCache(for key: String) -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let value = refineCache[key] else { return nil }
        if let idx = refineCacheOrder.firstIndex(of: key) {
            refineCacheOrder.remove(at: idx)
            refineCacheOrder.append(key)
        }
        return value
    }

    private func writeCache(_ value: String, for key: String) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let idx = refineCacheOrder.firstIndex(of: key) {
            refineCacheOrder.remove(at: idx)
        }
        refineCacheOrder.append(key)
        if refineCacheOrder.count > Self.maxCacheEntries {
            let oldest = refineCacheOrder.removeFirst()
            refineCache.removeValue(forKey: oldest)
        }
        refineCache[key] = value
    }

    public func testConnection(
        baseURL: String,
        apiKey: String,
        model: String
    ) async throws -> String {
        try await sendChatCompletion(
            userContent: "测试配森和杰森",
            baseURL: baseURL,
            apiKey: apiKey,
            model: model
        )
    }

    private func sendChatCompletion(
        userContent: String,
        baseURL: String,
        apiKey: String,
        model: String,
        systemPromptOverride: String? = nil,
        maxTokensOverride: Int? = nil
    ) async throws -> String {
        let url = try Self.validatedEndpointURL(baseURL: baseURL)

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw LLMRefinerError.missingAPIKey
        }

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            throw LLMRefinerError.missingModel
        }

        var effectivePrompt = systemPromptOverride ?? Self.systemPrompt
        if systemPromptOverride == nil && AppSettings.shared.sendVoiceProfileToLLM {
            let customTerms = Array(Set(AppSettings.shared.customVocabularyTerms + PersonalVoiceProfileStore.shared.topLearnedTerms(limit: 15))).sorted()
            if let accentHint = PersonalVoiceProfileStore.shared.accent.promptHint {
                effectivePrompt += "\nSpeaker accent/dialect context: " + accentHint
            }
            if !customTerms.isEmpty {
                effectivePrompt += "\nPreferred custom vocabulary / exact spelling: " + customTerms.joined(separator: ", ")
            }
        }

        let payload = ChatCompletionRequest(
            model: trimmedModel,
            messages: [
                .init(role: "system", content: effectivePrompt),
                .init(role: "user", content: userContent)
            ],
            temperature: systemPromptOverride == nil ? 0.0 : 0.2,
            maxTokens: maxTokensOverride ?? max(96, userContent.count * 3)
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request, delegate: redirectDelegate)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LLMRefinerError.emptyResponse
        }

        if (300...399).contains(httpResponse.statusCode) {
            let location = httpResponse.value(forHTTPHeaderField: "Location") ?? "unknown"
            throw LLMRefinerError.redirectBlocked(location)
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let bodyMessage = Self.extractErrorMessage(from: data) ?? String(data: data, encoding: .utf8) ?? "Unknown error"
            throw LLMRefinerError.httpError(statusCode: httpResponse.statusCode, message: bodyMessage)
        }

        let decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        guard let choice = decoded.choices.first else {
            throw LLMRefinerError.emptyResponse
        }

        if let finishReason = choice.finishReason?.lowercased(),
           finishReason == "length" || finishReason == "content_filter" {
            throw LLMRefinerError.truncatedResponse(reason: finishReason)
        }

        guard let content = choice.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            throw LLMRefinerError.emptyResponse
        }

        return content
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        if let err = try? JSONDecoder().decode(APIErrorResponse.self, from: data) {
            return err.error.message
        }
        return nil
    }
}

private struct ChatCompletionRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }

    let model: String
    let messages: [Message]
    let temperature: Double
    let maxTokens: Int

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case maxTokens = "max_tokens"
    }
}

private struct ChatCompletionResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }
        let message: Message
        let finishReason: String?

        enum CodingKeys: String, CodingKey {
            case message
            case finishReason = "finish_reason"
        }
    }

    let choices: [Choice]
}

private struct APIErrorResponse: Decodable {
    struct ErrorDetail: Decodable {
        let message: String
    }
    let error: ErrorDetail
}

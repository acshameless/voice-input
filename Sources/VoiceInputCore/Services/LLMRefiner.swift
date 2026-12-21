import Foundation

public enum LLMRefinerError: LocalizedError, Equatable {
    case invalidBaseURL
    case insecureBaseURL
    case missingAPIKey
    case missingModel
    case httpError(statusCode: Int, message: String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Invalid API Base URL."
        case .insecureBaseURL:
            return "Insecure HTTP URL is only allowed for localhost/loopback endpoints. Use HTTPS for remote APIs."
        case .missingAPIKey:
            return "API Key is empty."
        case .missingModel:
            return "Model name is empty."
        case .httpError(let statusCode, let message):
            return "HTTP \(statusCode): \(message)"
        case .emptyResponse:
            return "LLM returned an empty response."
        }
    }
}

public protocol LLMRefining: Sendable {
    func refine(text: String, baseURL: String, apiKey: String, model: String) async throws -> String
    func testConnection(baseURL: String, apiKey: String, model: String) async throws -> String
}

public final class LLMRefiner: LLMRefining, @unchecked Sendable {
    public static let systemPrompt = """
    You are a strictly conservative speech-to-text error corrector for mixed Chinese and English voice dictation.

    Rules:
    1. ONLY fix obvious speech recognition errors:
       - Chinese homophone mistakes caused by ASR (同音错别字).
       - English technical terms, libraries, brands, or acronyms mistakenly transcribed into Chinese phonetics (e.g., 配森→Python, 杰森→JSON, 码克当→Markdown, 极特→Git, 达克→Docker, 瑞艾克特→React, 思威夫特→Swift).
       - Obvious ASR spacing or punctuation glitches.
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

    public init(session: URLSession? = nil) {
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 20
            self.session = URLSession(configuration: config)
        }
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
            if allowedLoopbackHosts.contains(host) {
                return url
            }
            throw LLMRefinerError.insecureBaseURL
        }

        throw LLMRefinerError.invalidBaseURL
    }

    public func refine(
        text: String,
        baseURL: String,
        apiKey: String,
        model: String
    ) async throws -> String {
        let trimmedInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty else { return text }

        return try await sendChatCompletion(
            userContent: trimmedInput,
            baseURL: baseURL,
            apiKey: apiKey,
            model: model
        )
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
        model: String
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

        let payload = ChatCompletionRequest(
            model: trimmedModel,
            messages: [
                .init(role: "system", content: Self.systemPrompt),
                .init(role: "user", content: userContent)
            ],
            temperature: 0.0
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LLMRefinerError.emptyResponse
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let bodyMessage = Self.extractErrorMessage(from: data) ?? String(data: data, encoding: .utf8) ?? "Unknown error"
            throw LLMRefinerError.httpError(statusCode: httpResponse.statusCode, message: bodyMessage)
        }

        let decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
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
}

private struct ChatCompletionResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }
        let message: Message
    }

    let choices: [Choice]
}

private struct APIErrorResponse: Decodable {
    struct ErrorDetail: Decodable {
        let message: String
    }
    let error: ErrorDetail
}

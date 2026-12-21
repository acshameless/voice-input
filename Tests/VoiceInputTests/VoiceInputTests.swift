import Carbon
import Foundation
import XCTest
@testable import VoiceInputCore

// MARK: - Test Doubles

private final class InMemorySecretStore: SecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func readSecret(account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[account]
    }

    @discardableResult
    func saveSecret(_ value: String, account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storage[account] = value
        return true
    }

    @discardableResult
    func deleteSecret(account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: account)
        return true
    }
}

private final class MockSpeechRecognizer: SpeechRecognizing {
    var onPartialResult: ((UInt64, String) -> Void)?
    var onAudioLevel: ((UInt64, Double) -> Void)?
    var onError: ((UInt64, Error) -> Void)?

    private var nextSessionID: UInt64 = 0
    var startError: Error?
    var stopOutcomesBySession: [UInt64: SpeechRecognitionOutcome] = [:]
    var stopDelayNanoseconds: UInt64 = 0
    private(set) var stopCallCount = 0
    private(set) var cancelledSessionIDs: [UInt64?] = []

    func startRecording(language: RecognitionLanguage) throws -> UInt64 {
        if let err = startError {
            throw err
        }
        nextSessionID += 1
        return nextSessionID
    }

    func stopRecording(sessionID: UInt64) async -> SpeechRecognitionOutcome {
        stopCallCount += 1
        if stopDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: stopDelayNanoseconds)
        }
        return stopOutcomesBySession[sessionID] ?? SpeechRecognitionOutcome(text: "hello", isFinal: true, timedOut: false)
    }

    func cancelRecording(sessionID: UInt64?) {
        cancelledSessionIDs.append(sessionID)
    }
}

@MainActor
private final class MockTextInjector: TextInjecting {
    private(set) var injectedTexts: [String] = []
    var outcomeToReturn: TextInjectionOutcome = .injected

    func inject(_ text: String) async -> TextInjectionOutcome {
        injectedTexts.append(text)
        return outcomeToReturn
    }
}

private final class MockLLMRefiner: LLMRefining, @unchecked Sendable {
    var result: Result<String, Error> = .success("refined text")
    var delayNanoseconds: UInt64 = 0
    private(set) var refineCallCount = 0

    func refine(text: String, baseURL: String, apiKey: String, model: String) async throws -> String {
        refineCallCount += 1
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return try result.get()
    }

    func testConnection(baseURL: String, apiKey: String, model: String) async throws -> String {
        try result.get()
    }
}

@MainActor
private final class MockFocusTracker: FocusTracking {
    var currentPID: pid_t? = 1001

    func currentFrontmostAppPID() -> pid_t? {
        currentPID
    }
}

@MainActor
private final class MockHUD: HUDPresenting {
    private(set) var shownPlaceholders: [String] = []
    private(set) var transcripts: [String] = []
    private(set) var audioLevels: [Double] = []
    private(set) var refiningShownCount = 0
    private(set) var notices: [String] = []
    private(set) var hideCount = 0

    func showRecording(placeholder: String) { shownPlaceholders.append(placeholder) }
    func updateAudioLevel(_ normalizedRMS: Double) { audioLevels.append(normalizedRMS) }
    func updateTranscript(_ text: String) { transcripts.append(text) }
    func showRefining() { refiningShownCount += 1 }
    func showTemporaryNotice(_ message: String) { notices.append(message) }
    func hide(completion: (() -> Void)?) {
        hideCount += 1
        completion?()
    }
}

private final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Tests

final class VoiceInputTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var secretStore: InMemorySecretStore!

    override func setUp() {
        super.setUp()
        suiteName = "com.voiceinput.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        secretStore = InMemorySecretStore()
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        secretStore = nil
        super.tearDown()
    }

    // MARK: Settings & Keychain Migration

    func testDefaultLanguageIsSimplifiedChineseAndPersists() {
        let settings = AppSettings(defaults: defaults, secretStore: secretStore)
        XCTAssertEqual(settings.language, .simplifiedChinese)
        XCTAssertEqual(settings.language.rawValue, "zh-CN")

        settings.language = .japanese
        let reloaded = AppSettings(defaults: defaults, secretStore: secretStore)
        XCTAssertEqual(reloaded.language, .japanese)
    }

    func testAllFiveLanguagesAvailable() {
        let codes = Set(RecognitionLanguage.allCases.map(\.rawValue))
        XCTAssertEqual(codes, ["zh-CN", "zh-TW", "en-US", "ja-JP", "ko-KR"])
    }

    func testLLMSettingsStoreAPIKeyInSecretStoreAndCanBeFullyCleared() {
        let settings = AppSettings(defaults: defaults, secretStore: secretStore)
        XCTAssertFalse(settings.llmEnabled)
        XCTAssertFalse(settings.isLLMConfigured)
        XCTAssertFalse(settings.shouldUseLLM)

        settings.llmBaseURL = "https://api.example.com/v1"
        settings.llmAPIKey = "sk-test-12345"
        settings.llmModel = "gpt-4o-mini"
        settings.llmEnabled = true

        // Must NOT be stored in plaintext UserDefaults
        XCTAssertNil(defaults.string(forKey: AppSettings.Keys.llmAPIKey))
        XCTAssertEqual(secretStore.readSecret(account: AppSettings.Keys.llmAPIKey), "sk-test-12345")
        XCTAssertTrue(settings.isLLMConfigured)
        XCTAssertTrue(settings.shouldUseLLM)

        // Fully clear API key
        settings.llmAPIKey = ""
        let reloaded = AppSettings(defaults: defaults, secretStore: secretStore)
        XCTAssertEqual(reloaded.llmAPIKey, "")
        XCTAssertNil(secretStore.readSecret(account: AppSettings.Keys.llmAPIKey))
        XCTAssertFalse(reloaded.isLLMConfigured)
        XCTAssertFalse(reloaded.shouldUseLLM)
    }

    func testLegacyUserDefaultsAPIKeyMigratesToSecretStoreAndDeletesPlaintext() {
        defaults.set("sk-legacy-secret", forKey: AppSettings.Keys.llmAPIKey)

        let settings = AppSettings(defaults: defaults, secretStore: secretStore)
        XCTAssertEqual(settings.llmAPIKey, "sk-legacy-secret")
        XCTAssertNil(defaults.string(forKey: AppSettings.Keys.llmAPIKey))
        XCTAssertEqual(secretStore.readSecret(account: AppSettings.Keys.llmAPIKey), "sk-legacy-secret")
    }

    // MARK: Waveform & RMS

    func testWaveformEnvelopeAttackReleaseAndBarWeights() {
        XCTAssertEqual(WaveformEnvelope.barWeights, [0.5, 0.8, 1.0, 0.75, 0.55])
        XCTAssertEqual(WaveformEnvelope.attackRate, 0.40, accuracy: 1e-9)
        XCTAssertEqual(WaveformEnvelope.releaseRate, 0.15, accuracy: 1e-9)

        var env = WaveformEnvelope()
        XCTAssertEqual(env.update(targetLevel: 1.0), 0.40, accuracy: 1e-9)
        XCTAssertEqual(env.update(targetLevel: 0.0), 0.34, accuracy: 1e-9)

        let bars = env.barLevels(jitterGenerator: { 0.0 })
        XCTAssertEqual(bars.count, 5)
        for (idx, weight) in WaveformEnvelope.barWeights.enumerated() {
            XCTAssertEqual(bars[idx], 0.34 * weight, accuracy: 1e-9)
        }

        let jittered = env.barLevels()
        for (idx, weight) in WaveformEnvelope.barWeights.enumerated() {
            let expected = 0.34 * weight
            XCTAssertLessThanOrEqual(abs(jittered[idx] - expected), 0.04 + 1e-9)
        }
    }

    func testRMSNormalization() {
        let quiet = SpeechRecognizerService.normalizeRMS(0.001)
        let normal = SpeechRecognizerService.normalizeRMS(0.05)
        let loud = SpeechRecognizerService.normalizeRMS(0.3)

        XCTAssertLessThan(quiet, normal)
        XCTAssertLessThan(normal, loud)
        XCTAssertGreaterThanOrEqual(quiet, 0.0)
        XCTAssertLessThanOrEqual(loud, 1.0)
    }

    // MARK: Input Source Classification

    func testCJKInputSourceDetectionDoesNotMisclassifyNonCJKNonASCII() {
        XCTAssertTrue(InputSourceManager.isCJKMetadata(
            sourceID: "com.apple.inputmethod.SCIM.ITABC",
            languages: ["zh-Hans"],
            isASCIICapable: false
        ))
        XCTAssertTrue(InputSourceManager.isCJKMetadata(
            sourceID: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese",
            languages: ["ja"],
            isASCIICapable: false
        ))
        XCTAssertTrue(InputSourceManager.isCJKMetadata(
            sourceID: "im.rime.inputmethod.Squirrel.Hans",
            languages: ["zh-Hans"],
            isASCIICapable: true
        ))
        XCTAssertFalse(InputSourceManager.isCJKMetadata(
            sourceID: "com.apple.keylayout.ABC",
            languages: ["en"],
            isASCIICapable: true
        ))
        // Non-CJK non-ASCII layouts (Arabic, Hebrew, Russian) must NOT be treated as CJK
        XCTAssertFalse(InputSourceManager.isCJKMetadata(
            sourceID: "com.apple.keylayout.Arabic",
            languages: ["ar"],
            isASCIICapable: false
        ))
        XCTAssertFalse(InputSourceManager.isCJKMetadata(
            sourceID: "com.apple.keylayout.Hebrew",
            languages: ["he"],
            isASCIICapable: false
        ))
    }

    // MARK: Fn Key State Machine

    func testFnKeyStateMachinePressReleaseAndComboCancellation() {
        var sm = FnKeyStateMachine()

        // Press Fn alone -> fnDown (suppressed)
        XCTAssertEqual(
            sm.handleFlagsChanged(keyCode: Int64(kVK_Function), fnFlagPresent: true, hasOtherModifiers: false),
            .fnDown(suppressEvent: true)
        )
        // Release Fn -> fnUp (suppressed)
        XCTAssertEqual(
            sm.handleFlagsChanged(keyCode: Int64(kVK_Function), fnFlagPresent: false, hasOtherModifiers: false),
            .fnUp(suppressEvent: true)
        )

        // Fn + keyDown -> fnCancel, then release Fn does NOT emit fnUp
        XCTAssertEqual(
            sm.handleFlagsChanged(keyCode: Int64(kVK_Function), fnFlagPresent: true, hasOtherModifiers: false),
            .fnDown(suppressEvent: true)
        )
        XCTAssertEqual(sm.handleKeyDown(), .fnCancel(suppressEvent: false))
        XCTAssertEqual(
            sm.handleFlagsChanged(keyCode: Int64(kVK_Function), fnFlagPresent: false, hasOtherModifiers: false),
            .none(suppressEvent: true)
        )

        // Fn + modifier-only (e.g. Shift/Cmd/Ctrl/Opt) -> fnCancel, release Fn does NOT emit fnUp
        XCTAssertEqual(
            sm.handleFlagsChanged(keyCode: Int64(kVK_Function), fnFlagPresent: true, hasOtherModifiers: false),
            .fnDown(suppressEvent: true)
        )
        XCTAssertEqual(
            sm.handleFlagsChanged(keyCode: Int64(kVK_Shift), fnFlagPresent: true, hasOtherModifiers: true),
            .fnCancel(suppressEvent: false)
        )
        XCTAssertEqual(
            sm.handleFlagsChanged(keyCode: Int64(kVK_Function), fnFlagPresent: false, hasOtherModifiers: false),
            .none(suppressEvent: true)
        )

        // Event tap disabled while Fn is held -> fnCancel & resets state
        XCTAssertEqual(
            sm.handleFlagsChanged(keyCode: Int64(kVK_Function), fnFlagPresent: true, hasOtherModifiers: false),
            .fnDown(suppressEvent: true)
        )
        XCTAssertEqual(sm.handleTapDisabled(), .fnCancel(suppressEvent: false))
        XCTAssertFalse(sm.isFnDown)
    }

    // MARK: LLM URL Validation & HTTP Contract

    func testLLMEndpointURLPolicyEnforcesHTTPSAndAllowsLoopbackHTTP() {
        XCTAssertEqual(
            LLMRefiner.buildEndpointURL(baseURL: "https://api.openai.com/v1")?.absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            LLMRefiner.buildEndpointURL(baseURL: "https://api.openai.com/v1/")?.absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            LLMRefiner.buildEndpointURL(baseURL: "https://api.openai.com/v1/chat/completions")?.absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        // Loopback HTTP allowed for local LLM servers (Ollama, vLLM, etc.)
        XCTAssertEqual(
            LLMRefiner.buildEndpointURL(baseURL: "http://localhost:11434/v1")?.absoluteString,
            "http://localhost:11434/v1/chat/completions"
        )
        XCTAssertEqual(
            LLMRefiner.buildEndpointURL(baseURL: "http://127.0.0.1:8000/v1")?.absoluteString,
            "http://127.0.0.1:8000/v1/chat/completions"
        )
        // Remote HTTP must be rejected
        XCTAssertThrowsError(try LLMRefiner.validatedEndpointURL(baseURL: "http://example.com/v1")) { error in
            XCTAssertEqual(error as? LLMRefinerError, .insecureBaseURL)
        }
        XCTAssertNil(LLMRefiner.buildEndpointURL(baseURL: ""))
        XCTAssertNil(LLMRefiner.buildEndpointURL(baseURL: "not-a-url"))
    }

    func testLLMRefinerRequestHeadersPayloadAndErrorHandling() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        let refiner = LLMRefiner(session: session)

        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-mock")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")

            let responseJSON = #"{"choices":[{"message":{"content":"Python 和 JSON"}}]}"#
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(responseJSON.utf8))
        }

        let refined = try await refiner.refine(
            text: "配森和杰森",
            baseURL: "https://api.openai.com/v1",
            apiKey: "sk-mock",
            model: "gpt-4o-mini"
        )
        XCTAssertEqual(refined, "Python 和 JSON")

        // Non-2xx error propagation
        MockURLProtocol.handler = { request in
            let body = #"{"error":{"message":"Invalid API key"}}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }

        do {
            _ = try await refiner.refine(
                text: "测试",
                baseURL: "https://api.openai.com/v1",
                apiKey: "sk-bad",
                model: "gpt-4o-mini"
            )
            XCTFail("Expected HTTP 401 error")
        } catch let error as LLMRefinerError {
            XCTAssertEqual(error, .httpError(statusCode: 401, message: "Invalid API key"))
        }

        // Empty response error
        MockURLProtocol.handler = { request in
            let body = #"{"choices":[{"message":{"content":"   "}}]}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }

        do {
            _ = try await refiner.refine(
                text: "测试",
                baseURL: "https://api.openai.com/v1",
                apiKey: "sk-mock",
                model: "gpt-4o-mini"
            )
            XCTFail("Expected emptyResponse error")
        } catch let error as LLMRefinerError {
            XCTAssertEqual(error, .emptyResponse)
        }
    }

    // MARK: Dictation Session Controller (P1 Reentrancy, Generation Isolation, Focus Binding)

    @MainActor
    func testStopReentrancyDoesNotDoubleInject() async {
        let settings = AppSettings(defaults: defaults, secretStore: secretStore)
        let speech = MockSpeechRecognizer()
        speech.stopDelayNanoseconds = 80_000_000 // 80ms
        speech.stopOutcomesBySession[1] = SpeechRecognitionOutcome(text: "你好世界", isFinal: true, timedOut: false)

        let injector = MockTextInjector()
        let llm = MockLLMRefiner()
        let focus = MockFocusTracker()
        let hud = MockHUD()

        let controller = DictationSessionController(
            settings: settings,
            speechService: speech,
            textInjector: injector,
            llmRefiner: llm,
            focusTracker: focus,
            hud: hud
        )

        controller.handleFnDown()
        let firstTask = controller.handleFnUp()
        // Immediate second Fn Up while first stop is still awaiting must be ignored
        let secondTask = controller.handleFnUp()

        XCTAssertNotNil(firstTask)
        XCTAssertNil(secondTask)

        await firstTask?.value

        XCTAssertEqual(speech.stopCallCount, 1)
        XCTAssertEqual(injector.injectedTexts, ["你好世界"])
        XCTAssertEqual(controller.state, .idle)
    }

    @MainActor
    func testStaleCallbackFromOldSessionDoesNotPolluteNewSessionHUD() async {
        let settings = AppSettings(defaults: defaults, secretStore: secretStore)
        let speech = MockSpeechRecognizer()
        let injector = MockTextInjector()
        let llm = MockLLMRefiner()
        let focus = MockFocusTracker()
        let hud = MockHUD()

        let controller = DictationSessionController(
            settings: settings,
            speechService: speech,
            textInjector: injector,
            llmRefiner: llm,
            focusTracker: focus,
            hud: hud
        )

        // Session 1 starts and cancels
        controller.handleFnDown()
        controller.handleFnCancel()

        // Session 2 starts
        controller.handleFnDown()
        // Late partial result from Session 1 arrives during Session 2
        speech.onPartialResult?(1, "stale session 1 text")
        speech.onPartialResult?(2, "fresh session 2 text")

        try? await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertEqual(hud.transcripts, ["fresh session 2 text"])
    }

    @MainActor
    func testFocusChangeDuringLLMRefinementCancelsInjection() async {
        let settings = AppSettings(defaults: defaults, secretStore: secretStore)
        settings.llmEnabled = true
        settings.llmBaseURL = "https://api.openai.com/v1"
        settings.llmAPIKey = "sk-test"
        settings.llmModel = "gpt-4o-mini"

        let speech = MockSpeechRecognizer()
        speech.stopOutcomesBySession[1] = SpeechRecognitionOutcome(text: "秘密内容", isFinal: true, timedOut: false)

        let injector = MockTextInjector()
        let llm = MockLLMRefiner()
        llm.delayNanoseconds = 50_000_000
        llm.result = .success("秘密内容")

        let focus = MockFocusTracker()
        focus.currentPID = 1001
        let hud = MockHUD()

        let controller = DictationSessionController(
            settings: settings,
            speechService: speech,
            textInjector: injector,
            llmRefiner: llm,
            focusTracker: focus,
            hud: hud
        )

        controller.handleFnDown()
        let task = controller.handleFnUp()

        // User switches to another app while LLM is refining
        try? await Task.sleep(nanoseconds: 15_000_000)
        focus.currentPID = 2002

        await task?.value

        XCTAssertTrue(injector.injectedTexts.isEmpty)
        XCTAssertEqual(hud.notices.last, "Focus changed — cancelled")
        XCTAssertEqual(controller.state, .idle)
    }

    @MainActor
    func testLLMFailureFallsBackToRawTranscript() async {
        let settings = AppSettings(defaults: defaults, secretStore: secretStore)
        settings.llmEnabled = true
        settings.llmBaseURL = "https://api.openai.com/v1"
        settings.llmAPIKey = "sk-test"
        settings.llmModel = "gpt-4o-mini"

        let speech = MockSpeechRecognizer()
        speech.stopOutcomesBySession[1] = SpeechRecognitionOutcome(text: "原始文本", isFinal: true, timedOut: false)

        let injector = MockTextInjector()
        let llm = MockLLMRefiner()
        llm.result = .failure(LLMRefinerError.httpError(statusCode: 500, message: "Server Error"))

        let focus = MockFocusTracker()
        let hud = MockHUD()

        let controller = DictationSessionController(
            settings: settings,
            speechService: speech,
            textInjector: injector,
            llmRefiner: llm,
            focusTracker: focus,
            hud: hud
        )

        controller.handleFnDown()
        await controller.handleFnUp()?.value

        XCTAssertEqual(injector.injectedTexts, ["原始文本"])
        XCTAssertEqual(controller.state, .idle)
    }
}

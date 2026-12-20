import XCTest
@testable import VoiceInputCore

final class VoiceInputTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.voiceinput.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testDefaultLanguageIsSimplifiedChineseAndPersists() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.language, .simplifiedChinese)
        XCTAssertEqual(settings.language.rawValue, "zh-CN")

        settings.language = .japanese
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.language, .japanese)
    }

    func testAllFiveLanguagesAvailable() {
        let codes = Set(RecognitionLanguage.allCases.map(\.rawValue))
        XCTAssertEqual(codes, ["zh-CN", "zh-TW", "en-US", "ja-JP", "ko-KR"])
    }

    func testLLMSettingsAndAPIKeyCanBeFullyCleared() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.llmEnabled)
        XCTAssertFalse(settings.isLLMConfigured)
        XCTAssertFalse(settings.shouldUseLLM)

        settings.llmBaseURL = "https://api.example.com/v1"
        settings.llmAPIKey = "sk-test-12345"
        settings.llmModel = "gpt-4o-mini"
        settings.llmEnabled = true

        XCTAssertTrue(settings.isLLMConfigured)
        XCTAssertTrue(settings.shouldUseLLM)

        // Fully clear API key
        settings.llmAPIKey = ""
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.llmAPIKey, "")
        XCTAssertFalse(reloaded.isLLMConfigured)
        XCTAssertFalse(reloaded.shouldUseLLM)
    }

    func testWaveformEnvelopeAttackReleaseAndBarWeights() {
        XCTAssertEqual(WaveformEnvelope.barWeights, [0.5, 0.8, 1.0, 0.75, 0.55])
        XCTAssertEqual(WaveformEnvelope.attackRate, 0.40, accuracy: 1e-9)
        XCTAssertEqual(WaveformEnvelope.releaseRate, 0.15, accuracy: 1e-9)

        var env = WaveformEnvelope()
        // Attack: 0 -> 1.0 by 40% = 0.40
        let afterAttack = env.update(targetLevel: 1.0)
        XCTAssertEqual(afterAttack, 0.40, accuracy: 1e-9)

        // Release: 0.40 -> 0.0 by 15% = 0.40 * 0.85 = 0.34
        let afterRelease = env.update(targetLevel: 0.0)
        XCTAssertEqual(afterRelease, 0.34, accuracy: 1e-9)

        // Bar levels with zero jitter match weights * smoothedLevel
        let bars = env.barLevels(jitterGenerator: { 0.0 })
        XCTAssertEqual(bars.count, 5)
        for (idx, weight) in WaveformEnvelope.barWeights.enumerated() {
            XCTAssertEqual(bars[idx], 0.34 * weight, accuracy: 1e-9)
        }

        // Jitter stays within ±4%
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

    func testCJKInputSourceDetection() {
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
        XCTAssertFalse(InputSourceManager.isCJKMetadata(
            sourceID: "com.apple.keylayout.US",
            languages: ["en"],
            isASCIICapable: true
        ))
    }

    func testLLMEndpointURLBuilder() {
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
        XCTAssertNil(LLMRefiner.buildEndpointURL(baseURL: ""))
        XCTAssertNil(LLMRefiner.buildEndpointURL(baseURL: "not-a-url"))
    }
}

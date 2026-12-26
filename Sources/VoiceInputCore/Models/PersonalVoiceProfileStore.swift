import Foundation

/// Selectable local accent / dialect profile to improve recognition accuracy for regional English & Chinese speakers.
public enum AccentProfile: String, CaseIterable, Codable, Sendable {
    case standard = "standard"
    case englishUS = "en-US"
    case englishUK = "en-GB"
    case englishAU = "en-AU"
    case englishIN = "en-IN"
    case chineseCantonese = "zh-yue"
    case chineseSouthwest = "zh-sw"
    case chineseSouthern = "zh-south"

    public var displayName: String {
        switch self {
        case .standard: return "Standard / Auto"
        case .englishUS: return "English (US / American)"
        case .englishUK: return "English (UK / British)"
        case .englishAU: return "English (Australian)"
        case .englishIN: return "English (Indian / Singapore)"
        case .chineseCantonese: return "中文 (粤语 / 华南口音)"
        case .chineseSouthwest: return "中文 (西南官话 / 川渝口音)"
        case .chineseSouthern: return "中文 (吴语 / 南方口音)"
        }
    }

    /// Optional Apple Speech locale override when user dictates in English with a specific regional accent.
    public var englishLocaleOverride: Locale? {
        switch self {
        case .englishUS: return Locale(identifier: "en-US")
        case .englishUK: return Locale(identifier: "en-GB")
        case .englishAU: return Locale(identifier: "en-AU")
        case .englishIN: return Locale(identifier: "en-IN")
        default: return nil
        }
    }

    /// Concise local conditioning note for LLM refinement / Whisper dialect awareness.
    public var promptHint: String? {
        switch self {
        case .standard: return nil
        case .englishUS: return "Speaker uses American English accent."
        case .englishUK: return "Speaker uses British English accent and spelling."
        case .englishAU: return "Speaker uses Australian English accent."
        case .englishIN: return "Speaker uses Indian/Singaporean English accent."
        case .chineseCantonese: return "Speaker has a Cantonese/Southern Chinese accent (watch flat/retroflex & nasal homophones)."
        case .chineseSouthwest: return "Speaker has a Sichuan/Southwestern Mandarin accent (watch n/l, f/h, z/zh homophones)."
        case .chineseSouthern: return "Speaker has a Wu/Southern Chinese accent (watch in/ing, en/eng, z/zh homophones)."
        }
    }
}

public enum DetectedTone: String, Codable, Sendable {
    case calm = "平和"
    case inquisitive = "疑问"
    case energetic = "激昂"

    public static func infer(text: String, peakRMS: Double) -> DetectedTone {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("？") || trimmed.hasSuffix("?") {
            return .inquisitive
        }
        if trimmed.hasSuffix("！") || trimmed.hasSuffix("!") || peakRMS >= 0.78 {
            return .energetic
        }
        return .calm
    }
}

/// 100% on-device adaptive voice memory (< 20 KB JSON in UserDefaults).
/// Remembers recurring technical terms, personal names, accent/dialect preference, and tone patterns
/// locally on this Mac to steadily improve recognition accuracy without ever uploading a profile.
public final class PersonalVoiceProfileStore: @unchecked Sendable {
    public static let shared = PersonalVoiceProfileStore()

    private struct Snapshot: Codable {
        var accent: AccentProfile = .standard
        var termFrequencies: [String: Int] = [:]
        var totalDictations: Int = 0
        var voiceprintVector: [Float]? = nil
        var voiceprintSamplesCount: Int = 0
        var voiceprintFilterEnabled: Bool = true
    }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let storageKey = "VoiceInput.personalVoiceProfile"
    private let maxTrackedTerms = 180
    private var state: Snapshot

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(Snapshot.self, from: data) {
            self.state = decoded
        } else {
            self.state = Snapshot()
        }
    }

    public var accent: AccentProfile {
        get {
            lock.lock()
            defer { lock.unlock() }
            return state.accent
        }
        set {
            lock.lock()
            state.accent = newValue
            persistLocked()
            lock.unlock()
            NotificationCenter.default.post(name: .voiceInputSettingsDidChange, object: AppSettings.shared)
        }
    }

    public var totalDictations: Int {
        lock.lock()
        defer { lock.unlock() }
        return state.totalDictations
    }

    public var voiceprintFilterEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return state.voiceprintFilterEnabled
        }
        set {
            lock.lock()
            state.voiceprintFilterEnabled = newValue
            persistLocked()
            lock.unlock()
            NotificationCenter.default.post(name: .voiceInputSettingsDidChange, object: AppSettings.shared)
        }
    }

    public var voiceprintSamplesCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return state.voiceprintSamplesCount
    }

    /// Requires at least 3 enrolled voice samples before actively filtering out other speakers.
    public var enrolledVoiceprint: [Float]? {
        lock.lock()
        defer { lock.unlock() }
        guard state.voiceprintSamplesCount >= 3 else { return nil }
        return state.voiceprintVector
    }

    /// Updates the local speaker voiceprint from a clean utterance (100% on-device EMA).
    public func enrollVoiceprint(from samples: [Int16]) {
        guard let vec = SpeakerVoiceprintFilter.extractVector(from: samples) else { return }
        lock.lock()
        state.voiceprintVector = SpeakerVoiceprintFilter.blend(existing: state.voiceprintVector, sample: vec)
        state.voiceprintSamplesCount += 1
        persistLocked()
        lock.unlock()
    }

    /// Returns the top recurring personal / technical terms learned locally (sorted by frequency).
    public func topLearnedTerms(limit: Int = 20) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return state.termFrequencies
            .filter { $0.value >= 2 }
            .sorted { a, b in a.value == b.value ? a.key < b.key : a.value > b.value }
            .prefix(limit)
            .map(\.key)
    }

    /// Extracts recurring technical identifiers / English proper terms from a completed transcript.
    public func learn(from transcript: String) {
        let tokens = Self.extractCandidateTerms(from: transcript)
        lock.lock()
        state.totalDictations += 1
        for token in tokens {
            state.termFrequencies[token, default: 0] += 1
        }
        // Strictly cap dictionary size to keep RAM & disk footprint negligible
        if state.termFrequencies.count > maxTrackedTerms {
            let trimmed = state.termFrequencies
                .sorted { $0.value > $1.value }
                .prefix(maxTrackedTerms)
            state.termFrequencies = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }
        persistLocked()
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        state = Snapshot()
        defaults.removeObject(forKey: storageKey)
        lock.unlock()
        NotificationCenter.default.post(name: .voiceInputSettingsDidChange, object: AppSettings.shared)
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: storageKey)
        }
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "that", "this", "with", "from", "have", "are", "was", "were",
        "you", "your", "not", "but", "can", "will", "just", "like", "what", "when", "where",
        "how", "why", "who", "all", "one", "two", "out", "about", "there", "their", "then"
    ]

    private static let candidateTermRegex = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9._+-]{2,24}"#)

    public static func extractCandidateTerms(from text: String) -> [String] {
        guard let regex = candidateTermRegex else {
            return []
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var result: [String] = []
        for match in matches {
            let word = ns.substring(with: match.range)
            if !stopWords.contains(word.lowercased()) {
                result.append(word)
            }
        }
        return result
    }
}

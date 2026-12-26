import Foundation

public struct DictationRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let text: String
    public let rawText: String?
    public let sourceAppName: String?
    public let engineLabel: String
    public let languageLabel: String
    public let latencyMs: Int

    public var hasDistinctRawText: Bool {
        guard let raw = rawText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return false }
        return raw != text
    }

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        text: String,
        rawText: String? = nil,
        sourceAppName: String? = nil,
        engineLabel: String,
        languageLabel: String,
        latencyMs: Int
    ) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
        self.rawText = rawText
        self.sourceAppName = sourceAppName
        self.engineLabel = engineLabel
        self.languageLabel = languageLabel
        self.latencyMs = latencyMs
    }
}

public extension Notification.Name {
    static let voiceInputHistoryDidChange = Notification.Name("VoiceInput.historyDidChange")
}

/// Lightweight persisted store of recent dictations (default 100, user-configurable) for 青竹传音箱.
public final class DictationHistoryStore: @unchecked Sendable {
    public static let shared = DictationHistoryStore()
    public static let defaultMaxRecords = 100

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let storageKey = "VoiceInput.dictationHistory"
    private var cache: [DictationRecord]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([DictationRecord].self, from: data) {
            self.cache = decoded
        } else {
            self.cache = []
        }
    }

    public var records: [DictationRecord] {
        lock.lock()
        defer { lock.unlock() }
        return cache
    }

    public func append(
        text: String,
        rawText: String? = nil,
        sourceAppName: String? = nil,
        engineLabel: String,
        languageLabel: String,
        latencyMs: Int
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let trimmedRaw = rawText?.trimmingCharacters(in: .whitespacesAndNewlines)

        let record = DictationRecord(
            text: trimmed,
            rawText: (trimmedRaw?.isEmpty == false) ? trimmedRaw : nil,
            sourceAppName: sourceAppName,
            engineLabel: engineLabel,
            languageLabel: languageLabel,
            latencyMs: max(0, latencyMs)
        )
        let limit = AppSettings.shared.historyLimit
        lock.lock()
        cache.insert(record, at: 0)
        if cache.count > limit {
            cache = Array(cache.prefix(limit))
        }
        persistLocked()
        lock.unlock()
        NotificationCenter.default.post(name: .voiceInputHistoryDidChange, object: self)
    }

    public func trimToLimit(_ limit: Int) {
        lock.lock()
        if cache.count > limit {
            cache = Array(cache.prefix(limit))
            persistLocked()
        }
        lock.unlock()
        NotificationCenter.default.post(name: .voiceInputHistoryDidChange, object: self)
    }

    public func delete(id: UUID) {
        lock.lock()
        cache.removeAll(where: { $0.id == id })
        persistLocked()
        lock.unlock()
        NotificationCenter.default.post(name: .voiceInputHistoryDidChange, object: self)
    }

    public func clearAll() {
        lock.lock()
        cache.removeAll()
        persistLocked()
        lock.unlock()
        NotificationCenter.default.post(name: .voiceInputHistoryDidChange, object: self)
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

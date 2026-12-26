import AppKit
import Foundation

public struct ClipboardRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let text: String
    public let sourceLabel: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        text: String,
        sourceLabel: String = "System"
    ) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
        self.sourceLabel = sourceLabel
    }
}

public extension Notification.Name {
    static let voiceInputClipboardHistoryDidChange = Notification.Name("VoiceInput.clipboardHistoryDidChange")
}

/// Persisted local Clipboard History (last 40 text items) integrated with 青竹传音箱 (Transcript Inbox).
/// Automatically snapshots prior clipboard text before dictation pastes and lets users restore any
/// past clipboard item in one click.
public final class ClipboardHistoryStore: @unchecked Sendable {
    public static let shared = ClipboardHistoryStore()
    public static let maxRecords = 40
    private static let maxStoredLength = 20_000

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let storageKey = "VoiceInput.clipboardHistory"
    private var cache: [ClipboardRecord]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([ClipboardRecord].self, from: data) {
            self.cache = decoded
        } else {
            self.cache = []
        }
    }

    public var records: [ClipboardRecord] {
        lock.lock()
        defer { lock.unlock() }
        return cache
    }

    public func append(text: String, sourceLabel: String = "System") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maxStoredLength else { return }

        lock.lock()
        // Deduplicate: if identical text already exists, bubble it to the top with fresh timestamp
        cache.removeAll(where: { $0.text == trimmed })
        cache.insert(ClipboardRecord(text: trimmed, sourceLabel: sourceLabel), at: 0)
        if cache.count > Self.maxRecords {
            cache = Array(cache.prefix(Self.maxRecords))
        }
        persistLocked()
        lock.unlock()
        NotificationCenter.default.post(name: .voiceInputClipboardHistoryDidChange, object: self)
    }

    /// Captures the current macOS pasteboard text (if any) before VoiceInput writes to it.
    @MainActor
    public func captureCurrentSystemClipboard(sourceLabel: String = "Previous Clipboard") {
        guard let current = NSPasteboard.general.string(forType: .string) else { return }
        append(text: current, sourceLabel: sourceLabel)
    }

    @MainActor
    public func restoreToSystemClipboard(_ record: ClipboardRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.text, forType: .string)
    }

    public func delete(id: UUID) {
        lock.lock()
        cache.removeAll(where: { $0.id == id })
        persistLocked()
        lock.unlock()
        NotificationCenter.default.post(name: .voiceInputClipboardHistoryDidChange, object: self)
    }

    public func clearAll() {
        lock.lock()
        cache.removeAll()
        persistLocked()
        lock.unlock()
        NotificationCenter.default.post(name: .voiceInputClipboardHistoryDidChange, object: self)
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

import AppKit
import Carbon
import Foundation

public enum TextInjectionOutcome: Equatable, Sendable {
    case injected
    case skippedEmpty
    case failedCJKSwitch
    case failedEventCreation
}

@MainActor
public protocol TextInjecting: AnyObject {
    @discardableResult
    func inject(_ text: String) async -> TextInjectionOutcome
}

@MainActor
public final class TextInjector: TextInjecting {
    private struct PasteboardItemSnapshot {
        let dataByType: [NSPasteboard.PasteboardType: Data]
    }

    private struct ClipboardSnapshot {
        let items: [PasteboardItemSnapshot]
        let hasUnreadablePromisedItems: Bool
    }

    public init() {}

    /// Injects text into the currently focused input field via clipboard + Cmd+V.
    /// Temporarily switches CJK input sources to an ASCII layout during paste,
    /// snapshots the clipboard immediately before writing, and restores both
    /// the original input source and clipboard (when safely readable and unmodified).
    @discardableResult
    public func inject(_ text: String) async -> TextInjectionOutcome {
        guard !text.isEmpty else { return .skippedEmpty }

        // Detect CJK input method and temporarily switch to ASCII (ABC/US)
        var originalInputSource: TISInputSource?
        if let current = InputSourceManager.currentInputSource(),
           InputSourceManager.isCJKInputSource(current) {
            guard let asciiSource = InputSourceManager.findASCIIInputSource(),
                  InputSourceManager.selectInputSource(asciiSource) else {
                NSLog("VoiceInput: Failed to switch from CJK input source to ASCII before Cmd+V.")
                return .failedCJKSwitch
            }
            originalInputSource = current
            try? await Task.sleep(nanoseconds: 45_000_000) // 45ms for layout switch
        }

        // Always restore original input source if switched, even on early exit
        defer {
            if let original = originalInputSource {
                if !InputSourceManager.selectInputSource(original) {
                    NSLog("VoiceInput: Warning - failed to restore original CJK input source.")
                }
            }
        }

        // Snapshot clipboard immediately before overwriting to minimize race window
        let pasteboard = NSPasteboard.general
        let savedClipboard = snapshotPasteboard(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let injectedChangeCount = pasteboard.changeCount

        // Simulate Cmd+V
        guard postCommandV() else {
            if !savedClipboard.hasUnreadablePromisedItems && pasteboard.changeCount == injectedChangeCount {
                restorePasteboard(pasteboard, snapshot: savedClipboard)
            }
            return .failedEventCreation
        }

        // Allow target application (including Electron/web apps) time to consume Cmd+V
        try? await Task.sleep(nanoseconds: 220_000_000) // 220ms

        // Restore clipboard only if nothing else modified it and snapshot is complete
        if pasteboard.changeCount == injectedChangeCount && !savedClipboard.hasUnreadablePromisedItems {
            restorePasteboard(pasteboard, snapshot: savedClipboard)
        }

        return .injected
    }

    private func postCommandV() -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        let vKeyCode = CGKeyCode(kVK_ANSI_V)

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return false
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    private func snapshotPasteboard(_ pasteboard: NSPasteboard) -> ClipboardSnapshot {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else {
            return ClipboardSnapshot(items: [], hasUnreadablePromisedItems: false)
        }

        var snapshots: [PasteboardItemSnapshot] = []
        var hasUnreadable = false

        for item in items {
            var map: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    map[type] = data
                } else {
                    hasUnreadable = true
                }
            }
            if !map.isEmpty {
                snapshots.append(PasteboardItemSnapshot(dataByType: map))
            } else if !item.types.isEmpty {
                hasUnreadable = true
            }
        }

        return ClipboardSnapshot(items: snapshots, hasUnreadablePromisedItems: hasUnreadable)
    }

    private func restorePasteboard(_ pasteboard: NSPasteboard, snapshot: ClipboardSnapshot) {
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return }

        let restoredItems: [NSPasteboardItem] = snapshot.items.map { itemSnapshot in
            let item = NSPasteboardItem()
            for (type, data) in itemSnapshot.dataByType {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restoredItems)
    }
}

import AppKit
import Carbon
import Foundation

public final class TextInjector {
    private struct PasteboardItemSnapshot {
        let dataByType: [NSPasteboard.PasteboardType: Data]
    }

    public init() {}

    /// Injects text into the currently focused input field via clipboard + Cmd+V.
    /// Temporarily switches CJK input sources to an ASCII layout during paste,
    /// then restores both the original input source and original clipboard contents.
    @MainActor
    public func inject(_ text: String) async {
        guard !text.isEmpty else { return }

        let pasteboard = NSPasteboard.general
        let savedClipboard = snapshotPasteboard(pasteboard)

        // Detect CJK input method and temporarily switch to ASCII (ABC/US)
        var originalInputSource: TISInputSource?
        if let current = InputSourceManager.currentInputSource(),
           InputSourceManager.isCJKInputSource(current),
           let asciiSource = InputSourceManager.findASCIIInputSource() {
            originalInputSource = current
            InputSourceManager.selectInputSource(asciiSource)
            try? await Task.sleep(nanoseconds: 45_000_000) // 45ms for layout switch
        }

        // Write text to clipboard
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let injectedChangeCount = pasteboard.changeCount

        // Simulate Cmd+V
        postCommandV()

        // Allow target application time to consume the paste event
        try? await Task.sleep(nanoseconds: 130_000_000) // 130ms

        // Restore original input source if switched
        if let original = originalInputSource {
            InputSourceManager.selectInputSource(original)
        }

        // Wait briefly before restoring clipboard so slower apps (e.g. Electron/browsers) finish pasting
        try? await Task.sleep(nanoseconds: 90_000_000) // 90ms

        if pasteboard.changeCount == injectedChangeCount {
            restorePasteboard(pasteboard, snapshot: savedClipboard)
        }
    }

    private func postCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let vKeyCode = CGKeyCode(kVK_ANSI_V)

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [PasteboardItemSnapshot] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.compactMap { item in
            var map: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    map[type] = data
                }
            }
            return map.isEmpty ? nil : PasteboardItemSnapshot(dataByType: map)
        }
    }

    private func restorePasteboard(_ pasteboard: NSPasteboard, snapshot: [PasteboardItemSnapshot]) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }

        let restoredItems: [NSPasteboardItem] = snapshot.map { itemSnapshot in
            let item = NSPasteboardItem()
            for (type, data) in itemSnapshot.dataByType {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restoredItems)
    }
}

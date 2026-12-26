import AppKit
import Foundation

/// Per-application context profile engine that adapts Auto-Enter safety and formatting
/// to the currently focused macOS application (Terminal/IDE vs Chat/IM vs Docs/Mail).
public enum AppProfileCategory: String, Equatable, Sendable {
    case terminalOrIDE = "Terminal / IDE"
    case chatOrIM = "Chat / IM"
    case documentOrMail = "Docs / Mail"
    case general = "General"
}

public enum AppProfileRuleEngine {
    private static let terminalAndIDEBundlePrefixes: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "io.alacritty",
        "net.kovidgoyal.kitty",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.apple.dt.Xcode",
        "com.jetbrains."
    ]

    private static let chatAndIMBundlePrefixes: [String] = [
        "com.tencent.xinWeChat",
        "com.tinyspeck.slackmacgap",
        "com.electron.lark",
        "com.bytedance.feishu",
        "ru.keepcoder.Telegram",
        "com.hnc.Discord",
        "com.apple.MobileSMS",
        "com.alibaba.DingTalkMac",
        "com.tencent.qq"
    ]

    private static let docAndMailBundlePrefixes: [String] = [
        "notion.id",
        "md.obsidian",
        "com.apple.mail",
        "com.apple.Notes",
        "com.apple.iWork.Pages",
        "com.microsoft.Word",
        "com.readdle.smartemail-Mac"
    ]

    public static func classify(bundleID: String?) -> AppProfileCategory {
        guard let id = bundleID, !id.isEmpty else { return .general }
        if terminalAndIDEBundlePrefixes.contains(where: { id.hasPrefix($0) }) {
            return .terminalOrIDE
        }
        if chatAndIMBundlePrefixes.contains(where: { id.hasPrefix($0) }) {
            return .chatOrIM
        }
        if docAndMailBundlePrefixes.contains(where: { id.hasPrefix($0) }) {
            return .documentOrMail
        }
        return .general
    }

    @MainActor
    public static func appInfo(forPID pid: pid_t?) -> (name: String?, bundleID: String?, category: AppProfileCategory) {
        guard let pid = pid, let app = NSRunningApplication(processIdentifier: pid) else {
            return (nil, nil, .general)
        }
        let bundleID = app.bundleIdentifier
        return (app.localizedName, bundleID, classify(bundleID: bundleID))
    }

    /// Determines whether Auto-Enter should fire for the target app.
    /// When `smartProfilesEnabled` is `true`, Terminals/IDEs and long-form Docs/Mail automatically
    /// suppress accidental Enter sends while Chat/IM and general inputs follow the user's global setting.
    public static func shouldAutoPressEnter(
        globalAutoEnter: Bool,
        smartProfilesEnabled: Bool,
        category: AppProfileCategory
    ) -> Bool {
        guard globalAutoEnter else { return false }
        guard smartProfilesEnabled else { return true }
        switch category {
        case .terminalOrIDE, .documentOrMail:
            return false
        case .chatOrIM, .general:
            return true
        }
    }
}

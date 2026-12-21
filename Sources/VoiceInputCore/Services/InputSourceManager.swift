import Carbon
import Foundation

public enum InputSourceManager {
    private static let cjkIDKeywords: [String] = [
        "scim",
        "tcim",
        "kotoeri",
        "japanese",
        "korean",
        "pinyin",
        "wubi",
        "shuangpin",
        "cangjie",
        "zhuyin",
        "sogou",
        "rime",
        "squirrel",
        "baidu.inputmethod",
        "wechat.inputmethod",
        "chinese"
    ]

    public static func currentInputSource() -> TISInputSource? {
        TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
    }

    public static func inputSourceID(_ source: TISInputSource) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    public static func inputSourceLanguages(_ source: TISInputSource) -> [String] {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else {
            return []
        }
        return (Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue() as? [String]) ?? []
    }

    public static func isASCIICapable(_ source: TISInputSource) -> Bool {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else {
            return true
        }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue())
    }

    public static func isCJKInputSource(_ source: TISInputSource) -> Bool {
        let sourceID = inputSourceID(source) ?? ""
        let languages = inputSourceLanguages(source)
        let asciiCapable = isASCIICapable(source)
        return isCJKMetadata(sourceID: sourceID, languages: languages, isASCIICapable: asciiCapable)
    }

    /// Pure metadata helper for CJK input source detection (only CJK languages and known CJK IME IDs;
    /// non-CJK non-ASCII layouts such as Arabic/Hebrew are NOT misclassified as CJK).
    public static func isCJKMetadata(sourceID: String, languages: [String], isASCIICapable: Bool) -> Bool {
        _ = isASCIICapable
        for lang in languages {
            let lower = lang.lowercased()
            if lower.hasPrefix("zh") || lower.hasPrefix("ja") || lower.hasPrefix("ko") {
                return true
            }
        }

        let lowerID = sourceID.lowercased()
        for keyword in cjkIDKeywords where lowerID.contains(keyword) {
            return true
        }

        return false
    }

    public static func findASCIIInputSource() -> TISInputSource? {
        let preferredIDs = [
            "com.apple.keylayout.ABC",
            "com.apple.keylayout.US"
        ]

        for id in preferredIDs {
            let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
            if let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
               let first = list.first {
                return first
            }
        }

        return TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
    }

    @discardableResult
    public static func selectInputSource(_ source: TISInputSource) -> Bool {
        TISSelectInputSource(source) == noErr
    }
}

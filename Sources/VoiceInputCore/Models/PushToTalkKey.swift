import Carbon
import CoreGraphics
import Foundation

public enum PushToTalkKey: String, CaseIterable, Codable, Sendable {
    case fn = "fn"
    case rightOption = "rightOption"
    case rightCommand = "rightCommand"
    case rightControl = "rightControl"
    case leftControl = "leftControl"

    public static let defaultKey: PushToTalkKey = .fn

    public var keyCode: Int64 {
        switch self {
        case .fn: return Int64(kVK_Function)
        case .rightOption: return Int64(kVK_RightOption)
        case .rightCommand: return Int64(kVK_RightCommand)
        case .rightControl: return Int64(kVK_RightControl)
        case .leftControl: return Int64(kVK_Control)
        }
    }

    public var modifierFlag: CGEventFlags {
        switch self {
        case .fn: return .maskSecondaryFn
        case .rightOption: return .maskAlternate
        case .rightCommand: return .maskCommand
        case .rightControl, .leftControl: return .maskControl
        }
    }

    /// Other modifier flags that indicate a key combination rather than solo push-to-talk.
    public var otherModifiersMask: CGEventFlags {
        let all: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
        return all.subtracting(modifierFlag)
    }

    /// Suppress Fn press/release to prevent macOS Emoji & Symbols picker.
    public var shouldSuppressFlagsChanged: Bool {
        self == .fn
    }

    public var displayName: String {
        switch self {
        case .fn: return "Fn (Globe)"
        case .rightOption: return "Right Option (⌥)"
        case .rightCommand: return "Right Command (⌘)"
        case .rightControl: return "Right Control (⌃)"
        case .leftControl: return "Left Control (⌃)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .fn: return "Fn"
        case .rightOption: return "Right ⌥"
        case .rightCommand: return "Right ⌘"
        case .rightControl: return "Right ⌃"
        case .leftControl: return "Left ⌃"
        }
    }
}

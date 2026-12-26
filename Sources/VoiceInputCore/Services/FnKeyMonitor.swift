import ApplicationServices
import Carbon
import Foundation

/// Pure state machine for push-to-talk hotkey detection (Fn or configurable modifier key),
/// combo cancellation (including CapsLock), synthetic-event filtering, and tap-disable recovery.
public struct FnKeyStateMachine {
    public enum Action: Equatable {
        case none(suppressEvent: Bool)
        case fnDown(suppressEvent: Bool)
        case fnToggleLocked(suppressEvent: Bool)
        case fnUp(suppressEvent: Bool)
        case fnCancel(suppressEvent: Bool)
    }

    public private(set) var hotkey: PushToTalkKey
    public private(set) var isFnDown = false
    public private(set) var isToggleLocked = false
    public private(set) var fnComboTriggered = false
    private var capsLockActiveAtFnDown = false
    private var lastTapDownTime: TimeInterval = 0
    private var lastTapUpTime: TimeInterval = 0
    private static let doubleTapWindow: TimeInterval = 0.32
    private static let maxShortTapDuration: TimeInterval = 0.25

    public init(hotkey: PushToTalkKey = .defaultKey) {
        self.hotkey = hotkey
    }

    public mutating func setHotkey(_ newHotkey: PushToTalkKey) -> Action {
        hotkey = newHotkey
        if isFnDown || isToggleLocked {
            isFnDown = false
            isToggleLocked = false
            fnComboTriggered = false
            return .fnCancel(suppressEvent: false)
        }
        return .none(suppressEvent: false)
    }

    public mutating func handleTapDisabled() -> Action {
        guard isFnDown || isToggleLocked else { return .none(suppressEvent: false) }
        isFnDown = false
        isToggleLocked = false
        fnComboTriggered = false
        return .fnCancel(suppressEvent: false)
    }

    public mutating func unlockToggleIfNeeded() {
        isToggleLocked = false
        isFnDown = false
        fnComboTriggered = false
    }

    /// Handles a keyDown event. Synthetic events (e.g., our own Cmd+V or third-party injected events)
    /// are passed through without altering hotkey state.
    public mutating func handleKeyDown(isSynthetic: Bool = false) -> Action {
        guard !isSynthetic else { return .none(suppressEvent: false) }
        if isFnDown && !fnComboTriggered {
            fnComboTriggered = true
            return .fnCancel(suppressEvent: false)
        }
        return .none(suppressEvent: false)
    }

    public mutating func handleFlagsChanged(
        keyCode: Int64,
        fnFlagPresent: Bool,
        hasOtherModifiers: Bool,
        capsLockActive: Bool = false,
        timestamp: TimeInterval? = nil
    ) -> Action {
        let isTargetKey = (keyCode == hotkey.keyCode)
        let isCapsLockKey = (keyCode == Int64(kVK_CapsLock))
        let suppress = hotkey.shouldSuppressFlagsChanged

        if isTargetKey {
            if fnFlagPresent && !hasOtherModifiers {
                if isToggleLocked {
                    // Second press while hands-free locked -> finish and stop dictation
                    isToggleLocked = false
                    isFnDown = false
                    fnComboTriggered = false
                    lastTapUpTime = 0
                    return .fnUp(suppressEvent: suppress)
                }
                if !isFnDown {
                    isFnDown = true
                    fnComboTriggered = false
                    capsLockActiveAtFnDown = capsLockActive
                    if let now = timestamp, lastTapUpTime > 0, (now - lastTapUpTime) <= Self.doubleTapWindow {
                        // Quick double-tap enters Hands-Free Toggle Lock mode!
                        isToggleLocked = true
                        lastTapUpTime = 0
                        lastTapDownTime = 0
                        return .fnToggleLocked(suppressEvent: suppress)
                    }
                    lastTapDownTime = timestamp ?? 0
                    return .fnDown(suppressEvent: suppress)
                }
                return .none(suppressEvent: suppress)
            } else if !fnFlagPresent && isFnDown {
                let wasCombo = fnComboTriggered
                isFnDown = false
                fnComboTriggered = false
                if isToggleLocked {
                    // Release after entering toggle-lock stays recording hands-free
                    return .none(suppressEvent: suppress)
                }
                // Only record a short tap (< 250ms) as eligible for double-tap hands-free lock
                // so normal back-to-back dictations never accidentally trigger Toggle Lock.
                if !wasCombo, let now = timestamp, lastTapDownTime > 0, (now - lastTapDownTime) <= Self.maxShortTapDuration {
                    lastTapUpTime = now
                } else {
                    lastTapUpTime = 0
                }
                return wasCombo ? .none(suppressEvent: suppress) : .fnUp(suppressEvent: suppress)
            } else if isFnDown {
                if hasOtherModifiers && !fnComboTriggered {
                    fnComboTriggered = true
                    isToggleLocked = false
                    return .fnCancel(suppressEvent: suppress)
                }
                return .none(suppressEvent: suppress)
            }
            return .none(suppressEvent: false)
        }

        // Non-target flagsChanged event (another modifier or CapsLock pressed while hotkey is held)
        if isFnDown {
            if !fnFlagPresent {
                let wasCombo = fnComboTriggered
                isFnDown = false
                fnComboTriggered = false
                return wasCombo ? .none(suppressEvent: false) : .fnUp(suppressEvent: false)
            }
            let capsLockToggled = isCapsLockKey || (capsLockActive != capsLockActiveAtFnDown)
            if (hasOtherModifiers || capsLockToggled) && !fnComboTriggered {
                fnComboTriggered = true
                return .fnCancel(suppressEvent: false)
            }
        }

        return .none(suppressEvent: false)
    }
}

public final class FnKeyMonitor {
    public var onFnDown: (() -> Void)?
    public var onFnToggleLocked: (() -> Void)?
    public var onFnUp: (() -> Void)?
    public var onFnCancel: (() -> Void)?
    public var onEscapePressed: (() -> Void)?
    public var onTabPressed: (() -> Void)?
    public var onTapStatusChanged: ((Bool) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var stateMachine: FnKeyStateMachine

    public var isRunning: Bool {
        eventTap != nil
    }

    public var isTapActive: Bool {
        guard let tap = eventTap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    public init(hotkey: PushToTalkKey = .defaultKey) {
        self.stateMachine = FnKeyStateMachine(hotkey: hotkey)
    }

    deinit {
        stop()
    }

    public func setHotkey(_ hotkey: PushToTalkKey) {
        let action = stateMachine.setHotkey(hotkey)
        if case .fnCancel = action {
            DispatchQueue.main.async { [weak self] in
                self?.onFnCancel?()
            }
        }
    }

    public static func isAccessibilityGranted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    public func start() -> Bool {
        if let tap = eventTap {
            if CGEvent.tapIsEnabled(tap: tap) {
                return true
            }
            CGEvent.tapEnable(tap: tap, enable: true)
            if CGEvent.tapIsEnabled(tap: tap) {
                return true
            }
            stop()
        }

        let eventMask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(eventMask),
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<FnKeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return monitor.handleEvent(type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            notifyTapStatus(false)
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            notifyTapStatus(false)
            return false
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        guard CGEvent.tapIsEnabled(tap: tap) else {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(tap)
            notifyTapStatus(false)
            return false
        }

        self.eventTap = tap
        self.runLoopSource = source
        notifyTapStatus(true)
        return true
    }

    public func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        stateMachine = FnKeyStateMachine(hotkey: stateMachine.hotkey)
    }

    private func notifyTapStatus(_ active: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onTapStatusChanged?(active)
        }
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let action = stateMachine.handleTapDisabled()
            if case .fnCancel = action {
                DispatchQueue.main.async { [weak self] in
                    self?.onFnCancel?()
                }
            }
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
                if !CGEvent.tapIsEnabled(tap: tap) {
                    notifyTapStatus(false)
                }
            } else {
                notifyTapStatus(false)
            }
            return Unmanaged.passUnretained(event)
        }

        let action: FnKeyStateMachine.Action
        switch type {
        case .keyDown:
            let userData = event.getIntegerValueField(.eventSourceUserData)
            let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
            let isSynthetic = (userData == VoiceInputEventMarker.syntheticEventTag) || (sourcePID != 0)
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if !isSynthetic && keyCode == Int64(kVK_Escape) {
                stateMachine.unlockToggleIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.onEscapePressed?()
                }
            }
            // Feature #5 (Option C): Pressing Tab while recording toggles Voice Command Mode
            // without cancelling recording or typing a tab into the target app.
            if !isSynthetic && keyCode == Int64(kVK_Tab) && (stateMachine.isFnDown || stateMachine.isToggleLocked) {
                DispatchQueue.main.async { [weak self] in
                    self?.onTabPressed?()
                }
                return nil
            }
            action = stateMachine.handleKeyDown(isSynthetic: isSynthetic)
        case .flagsChanged:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let targetKey = stateMachine.hotkey
            let targetFlagPresent = flags.contains(targetKey.modifierFlag)
            let hasOtherModifiers = !flags.intersection(targetKey.otherModifiersMask).isEmpty
            let capsLockActive = flags.contains(.maskAlphaShift)
            action = stateMachine.handleFlagsChanged(
                keyCode: keyCode,
                fnFlagPresent: targetFlagPresent,
                hasOtherModifiers: hasOtherModifiers,
                capsLockActive: capsLockActive,
                timestamp: CFAbsoluteTimeGetCurrent()
            )
        default:
            return Unmanaged.passUnretained(event)
        }

        switch action {
        case .none(let suppress):
            return suppress ? nil : Unmanaged.passUnretained(event)
        case .fnDown(let suppress):
            DispatchQueue.main.async { [weak self] in
                self?.onFnDown?()
            }
            return suppress ? nil : Unmanaged.passUnretained(event)
        case .fnToggleLocked(let suppress):
            DispatchQueue.main.async { [weak self] in
                self?.onFnToggleLocked?()
            }
            return suppress ? nil : Unmanaged.passUnretained(event)
        case .fnUp(let suppress):
            DispatchQueue.main.async { [weak self] in
                self?.onFnUp?()
            }
            return suppress ? nil : Unmanaged.passUnretained(event)
        case .fnCancel(let suppress):
            DispatchQueue.main.async { [weak self] in
                self?.onFnCancel?()
            }
            return suppress ? nil : Unmanaged.passUnretained(event)
        }
    }
}

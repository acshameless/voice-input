import ApplicationServices
import Carbon
import Foundation

/// Pure state machine for Fn push-to-talk detection, combo cancellation, and tap-disable recovery.
public struct FnKeyStateMachine {
    public enum Action: Equatable {
        case none(suppressEvent: Bool)
        case fnDown(suppressEvent: Bool)
        case fnUp(suppressEvent: Bool)
        case fnCancel(suppressEvent: Bool)
    }

    public private(set) var isFnDown = false
    public private(set) var fnComboTriggered = false

    public init() {}

    public mutating func handleTapDisabled() -> Action {
        guard isFnDown else { return .none(suppressEvent: false) }
        isFnDown = false
        fnComboTriggered = false
        return .fnCancel(suppressEvent: false)
    }

    public mutating func handleKeyDown() -> Action {
        if isFnDown && !fnComboTriggered {
            fnComboTriggered = true
            return .fnCancel(suppressEvent: false)
        }
        return .none(suppressEvent: false)
    }

    public mutating func handleFlagsChanged(
        keyCode: Int64,
        fnFlagPresent: Bool,
        hasOtherModifiers: Bool
    ) -> Action {
        let isFnKey = (keyCode == Int64(kVK_Function))

        if isFnKey {
            if fnFlagPresent && !hasOtherModifiers {
                if !isFnDown {
                    isFnDown = true
                    fnComboTriggered = false
                    return .fnDown(suppressEvent: true)
                }
                return .none(suppressEvent: true)
            } else if !fnFlagPresent && isFnDown {
                let wasCombo = fnComboTriggered
                isFnDown = false
                fnComboTriggered = false
                return wasCombo ? .none(suppressEvent: true) : .fnUp(suppressEvent: true)
            } else if isFnDown {
                // Another modifier changed while Fn key event fired
                if hasOtherModifiers && !fnComboTriggered {
                    fnComboTriggered = true
                    return .fnCancel(suppressEvent: true)
                }
                return .none(suppressEvent: true)
            }
            return .none(suppressEvent: false)
        }

        // Non-Fn flagsChanged event (e.g., Shift/Cmd/Ctrl/Opt pressed while Fn is held)
        if isFnDown {
            if !fnFlagPresent {
                let wasCombo = fnComboTriggered
                isFnDown = false
                fnComboTriggered = false
                return wasCombo ? .none(suppressEvent: false) : .fnUp(suppressEvent: false)
            } else if hasOtherModifiers && !fnComboTriggered {
                fnComboTriggered = true
                return .fnCancel(suppressEvent: false)
            }
        }

        return .none(suppressEvent: false)
    }
}

public final class FnKeyMonitor {
    public var onFnDown: (() -> Void)?
    public var onFnUp: (() -> Void)?
    public var onFnCancel: (() -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var stateMachine = FnKeyStateMachine()

    public var isRunning: Bool {
        eventTap != nil
    }

    public init() {}

    deinit {
        stop()
    }

    public static func isAccessibilityGranted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    public func start() -> Bool {
        if eventTap != nil {
            return true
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
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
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
        stateMachine = FnKeyStateMachine()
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
            }
            return Unmanaged.passUnretained(event)
        }

        let action: FnKeyStateMachine.Action
        switch type {
        case .keyDown:
            action = stateMachine.handleKeyDown()
        case .flagsChanged:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let fnFlagPresent = flags.contains(.maskSecondaryFn)
            let otherModifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
            let hasOtherModifiers = !flags.intersection(otherModifiers).isEmpty
            action = stateMachine.handleFlagsChanged(
                keyCode: keyCode,
                fnFlagPresent: fnFlagPresent,
                hasOtherModifiers: hasOtherModifiers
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

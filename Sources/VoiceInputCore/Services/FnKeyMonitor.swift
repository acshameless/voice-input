import ApplicationServices
import Carbon
import Foundation

public final class FnKeyMonitor {
    public var onFnDown: (() -> Void)?
    public var onFnUp: (() -> Void)?
    public var onFnCancel: (() -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isFnDown = false
    private var fnComboTriggered = false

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
        isFnDown = false
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .keyDown {
            // If user presses another key while holding Fn (e.g., Fn+Delete or Fn+Arrow),
            // cancel recording and let the key combo pass through normally.
            if isFnDown && !fnComboTriggered {
                fnComboTriggered = true
                DispatchQueue.main.async { [weak self] in
                    self?.onFnCancel?()
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .flagsChanged else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        let fnFlagPresent = flags.contains(.maskSecondaryFn)
        let otherModifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        let hasOtherModifiers = !flags.intersection(otherModifiers).isEmpty

        let isFnKey = (keyCode == Int64(kVK_Function))

        if isFnKey {
            if fnFlagPresent && !hasOtherModifiers {
                if !isFnDown {
                    isFnDown = true
                    fnComboTriggered = false
                    DispatchQueue.main.async { [weak self] in
                        self?.onFnDown?()
                    }
                }
                // Suppress Fn press to prevent macOS Emoji & Symbols picker
                return nil
            } else if !fnFlagPresent && isFnDown {
                let wasCombo = fnComboTriggered
                isFnDown = false
                fnComboTriggered = false
                if !wasCombo {
                    DispatchQueue.main.async { [weak self] in
                        self?.onFnUp?()
                    }
                }
                // Suppress Fn release to prevent macOS Emoji & Symbols picker
                return nil
            } else if isFnDown {
                return nil
            }
        } else if !fnFlagPresent && isFnDown {
            // Failsafe: if Fn was released without keyCode 63, ensure we stop recording
            let wasCombo = fnComboTriggered
            isFnDown = false
            fnComboTriggered = false
            if !wasCombo {
                DispatchQueue.main.async { [weak self] in
                    self?.onFnUp?()
                }
            }
        }

        return Unmanaged.passUnretained(event)
    }
}

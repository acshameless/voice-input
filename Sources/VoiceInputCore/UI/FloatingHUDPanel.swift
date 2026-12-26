import AppKit
import QuartzCore

/// Frameless capsule-shaped floating HUD panel centered at the bottom of the screen.
/// Uses NSPanel (.nonactivatingPanel) + NSVisualEffectView (.hudWindow), height 56px, corner radius 28px.
@MainActor
public final class FloatingHUDPanel: HUDPresenting {
    private static let panelHeight: CGFloat = 46
    private static let cornerRadius: CGFloat = 23
    private static let minTextWidth: CGFloat = 104
    private static let maxTextWidth: CGFloat = 520
    private static let leftPadding: CGFloat = 14
    private static let statusDotSize: CGFloat = 7
    private static let dotToWaveformSpacing: CGFloat = 9
    private static let interItemSpacing: CGFloat = 10
    private static let rightPadding: CGFloat = 16
    private static let bottomMargin: CGFloat = 76

    private static let entryDuration: TimeInterval = 0.16
    private static let resizeDuration: TimeInterval = 0.16
    private static let exitDuration: TimeInterval = 0.16

    private let panel: NSPanel
    private let effectView: NSVisualEffectView
    private let statusDotView: NSView
    private let waveformView: WaveformView
    private let textLabel: NSTextField

    private enum DisplayState {
        case hidden
        case showing
        case hiding
    }

    private var currentTextWidth: CGFloat = FloatingHUDPanel.minTextWidth
    private var displayState: DisplayState = .hidden
    private var hideGeneration = 0
    private var pendingHideCompletions: [() -> Void] = []
    private var noticeDismissTask: Task<Void, Never>?
    private var recordingTimerTask: Task<Void, Never>?
    private var recordingStartTime: CFAbsoluteTime = 0
    private var recordingBasePlaceholder: String = "Listening…"

    public init() {
        let initialWidth = Self.totalWidth(forTextWidth: Self.minTextWidth)
        let initialRect = NSRect(x: 0, y: 0, width: initialWidth, height: Self.panelHeight)

        let panel = NSPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true

        let effectView = NSVisualEffectView(frame: initialRect)
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.autoresizingMask = [.width, .height]
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = Self.cornerRadius
        effectView.layer?.masksToBounds = true
        effectView.layer?.backgroundColor = AtelierTheme.emerald.withAlphaComponent(0.88).cgColor
        effectView.layer?.borderWidth = 1.0
        effectView.layer?.borderColor = AtelierTheme.gold.withAlphaComponent(0.55).cgColor

        let statusDotView = NSView(frame: NSRect(
            x: Self.leftPadding,
            y: (Self.panelHeight - Self.statusDotSize) / 2.0,
            width: Self.statusDotSize,
            height: Self.statusDotSize
        ))
        statusDotView.wantsLayer = true
        statusDotView.layer?.cornerRadius = Self.statusDotSize / 2.0
        statusDotView.layer?.backgroundColor = AtelierTheme.statusRed.cgColor
        statusDotView.layer?.shadowColor = AtelierTheme.statusRed.cgColor
        statusDotView.layer?.shadowOpacity = 0.85
        statusDotView.layer?.shadowRadius = 4.0
        statusDotView.layer?.shadowOffset = .zero

        let waveformX = Self.leftPadding + Self.statusDotSize + Self.dotToWaveformSpacing
        let waveformView = WaveformView(frame: NSRect(
            x: waveformX,
            y: (Self.panelHeight - WaveformView.preferredSize.height) / 2.0,
            width: WaveformView.preferredSize.width,
            height: WaveformView.preferredSize.height
        ))

        let textLabel = NSTextField(labelWithString: "")
        textLabel.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        textLabel.textColor = AtelierTheme.ivory
        textLabel.lineBreakMode = .byTruncatingHead
        textLabel.maximumNumberOfLines = 1
        textLabel.usesSingleLineMode = true
        textLabel.alignment = .left
        textLabel.backgroundColor = .clear
        textLabel.isBezeled = false
        textLabel.isEditable = false
        textLabel.isSelectable = false
        textLabel.cell?.truncatesLastVisibleLine = true

        let labelX = waveformX + WaveformView.preferredSize.width + Self.interItemSpacing
        let labelHeight: CGFloat = 22
        textLabel.frame = NSRect(
            x: labelX,
            y: (Self.panelHeight - labelHeight) / 2.0,
            width: Self.minTextWidth,
            height: labelHeight
        )
        textLabel.autoresizingMask = [.width]

        effectView.addSubview(statusDotView)
        effectView.addSubview(waveformView)
        effectView.addSubview(textLabel)
        panel.contentView = effectView

        self.panel = panel
        self.effectView = effectView
        self.statusDotView = statusDotView
        self.waveformView = waveformView
        self.textLabel = textLabel
    }

    public func showRecording(placeholder: String = "Listening…") {
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        hideGeneration += 1
        recordingStartTime = CFAbsoluteTimeGetCurrent()
        recordingBasePlaceholder = placeholder
        currentTextWidth = Self.minTextWidth
        textLabel.stringValue = placeholder
        textLabel.textColor = AtelierTheme.ivoryMuted

        applyAccessibilityMaterialIfNeeded()
        panel.setAccessibilityRole(.popover)
        panel.setAccessibilityLabel("VoiceInput Dictation Status")

        let targetFrame = centeredFrame(forTextWidth: Self.minTextWidth)
        panel.setFrame(targetFrame, display: true)
        setStatusDot(color: AtelierTheme.statusRed, pulsing: true)
        waveformView.startAnimating()
        waveformView.setMode(.recording)

        presentWithSpringAnimation()

        // Live elapsed timer confirms active capture immediately for batch engines (Whisper / Qwen3)
        let gen = hideGeneration
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self = self, !Task.isCancelled, self.hideGeneration == gen else { return }
                let elapsed = CFAbsoluteTimeGetCurrent() - self.recordingStartTime
                if elapsed >= 0.3 {
                    let label = String(format: "%@  %.1fs", self.recordingBasePlaceholder, elapsed)
                    self.textLabel.stringValue = label
                    self.animateWidthIfNeeded(for: label)
                }
            }
        }
    }

    public func updateAudioLevel(_ normalizedRMS: Double) {
        waveformView.setAudioLevel(normalizedRMS)
    }

    public func updateTranscript(_ text: String) {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            textLabel.stringValue = "Listening…"
            textLabel.textColor = AtelierTheme.ivoryMuted
            animateWidthIfNeeded(for: "Listening…")
        } else {
            textLabel.stringValue = trimmed
            textLabel.textColor = AtelierTheme.ivory
            animateWidthIfNeeded(for: trimmed)
        }
    }

    public func showCommandMode(selectedCharCount: Int) {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        setStatusDot(color: NSColor.systemPurple, pulsing: true)
        waveformView.setMode(.recording)
        let label = "✦ 指令模式 (已选 \(selectedCharCount) 字) · 请说出改写指令"
        textLabel.stringValue = label
        textLabel.textColor = AtelierTheme.goldBright
        animateWidthIfNeeded(for: label)
    }

    public func showRefining() {
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        setStatusDot(color: AtelierTheme.goldBright, pulsing: true)
        waveformView.setMode(.refining)
        textLabel.stringValue = "Refining…"
        textLabel.textColor = AtelierTheme.goldBright
        animateWidthIfNeeded(for: "Refining…")
    }

    public func showTemporarySuccess(_ message: String) {
        noticeDismissTask?.cancel()
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        hideGeneration += 1
        setStatusDot(color: AtelierTheme.statusGreen, pulsing: false)
        waveformView.stopAnimating()
        textLabel.stringValue = message
        textLabel.textColor = AtelierTheme.statusGreen

        if displayState == .showing {
            animateWidthIfNeeded(for: message)
        } else {
            let measuredWidth = measuredTextWidth(for: message)
            currentTextWidth = measuredWidth
            panel.setFrame(centeredFrame(forTextWidth: measuredWidth), display: true)
            presentWithSpringAnimation()
        }

        let currentGen = hideGeneration
        noticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard let self = self, !Task.isCancelled, self.hideGeneration == currentGen else { return }
            self.hide(completion: nil)
        }
    }

    public func showTemporaryNotice(_ message: String) {
        noticeDismissTask?.cancel()
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        hideGeneration += 1
        setStatusDot(color: .systemOrange, pulsing: false)
        waveformView.setMode(.refining)
        textLabel.stringValue = message
        textLabel.textColor = NSColor.systemOrange

        if displayState == .showing {
            animateWidthIfNeeded(for: message)
        } else {
            let measuredWidth = measuredTextWidth(for: message)
            currentTextWidth = measuredWidth
            panel.setFrame(centeredFrame(forTextWidth: measuredWidth), display: true)
            presentWithSpringAnimation()
        }

        let currentGen = hideGeneration
        noticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard let self = self, !Task.isCancelled, self.hideGeneration == currentGen else { return }
            self.hide(completion: nil)
        }
    }

    public func hide(completion: (() -> Void)? = nil) {
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        recordingTimerTask?.cancel()
        recordingTimerTask = nil

        switch displayState {
        case .hidden:
            waveformView.stopAnimating()
            completion?()
            return
        case .hiding:
            // Already fading out: do NOT stop waveform early; coalesce completion callbacks
            if let completion = completion {
                pendingHideCompletions.append(completion)
            }
            return
        case .showing:
            displayState = .hiding
            if let completion = completion {
                pendingHideCompletions.append(completion)
            }
        }

        hideGeneration += 1
        let expectedGeneration = hideGeneration

        guard let layer = effectView.layer else {
            waveformView.stopAnimating()
            panel.orderOut(nil)
            displayState = .hidden
            flushHideCompletions()
            return
        }

        // Respect macOS Reduce Motion: use brief crossfade without scale jump
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion {
            let currentTransform = layer.presentation()?.transform ?? layer.transform
            layer.removeAllAnimations()
            layer.transform = currentTransform

            let endTransform = centeredScaleTransform(scale: 0.88, for: layer)
            let scaleOut = CABasicAnimation(keyPath: "transform")
            scaleOut.fromValue = NSValue(caTransform3D: currentTransform)
            scaleOut.toValue = NSValue(caTransform3D: endTransform)
            scaleOut.duration = Self.exitDuration
            scaleOut.timingFunction = CAMediaTimingFunction(name: .easeIn)
            scaleOut.fillMode = .forwards
            scaleOut.isRemovedOnCompletion = false
            layer.add(scaleOut, forKey: "hudExitScale")
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reduceMotion ? 0.12 : Self.exitDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.hideGeneration == expectedGeneration else { return }
                self.waveformView.stopAnimating()
                self.panel.orderOut(nil)
                self.effectView.layer?.removeAllAnimations()
                self.effectView.layer?.transform = CATransform3DIdentity
                self.panel.alphaValue = 1.0
                self.displayState = .hidden
                self.flushHideCompletions()
            }
        })
    }

    private func flushHideCompletions() {
        let callbacks = pendingHideCompletions
        pendingHideCompletions.removeAll()
        for callback in callbacks {
            callback()
        }
    }

    private func presentWithSpringAnimation() {
        flushHideCompletions()
        applyAccessibilityMaterialIfNeeded()
        guard let layer = effectView.layer else {
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
            displayState = .showing
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        layer.removeAllAnimations()
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        displayState = .showing

        if reduceMotion {
            layer.transform = CATransform3DIdentity
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
            return
        }

        let startTransform = centeredScaleTransform(scale: 0.86, for: layer)
        layer.transform = startTransform

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: startTransform)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = 0.65
        spring.stiffness = 460
        spring.damping = 26
        spring.initialVelocity = 3.5
        spring.duration = Self.entryDuration
        spring.fillMode = .forwards
        spring.isRemovedOnCompletion = true

        layer.transform = CATransform3DIdentity
        layer.add(spring, forKey: "hudEntrySpring")

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }
    }

    private func applyAccessibilityMaterialIfNeeded() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if reduceTransparency {
            effectView.state = .inactive
            effectView.layer?.backgroundColor = AtelierTheme.emeraldDeep.cgColor
            effectView.layer?.borderColor = AtelierTheme.gold.withAlphaComponent(0.70).cgColor
            effectView.layer?.borderWidth = 1.25
        } else {
            effectView.state = .active
            effectView.layer?.backgroundColor = AtelierTheme.emerald.withAlphaComponent(0.88).cgColor
            effectView.layer?.borderColor = AtelierTheme.gold.withAlphaComponent(0.55).cgColor
            effectView.layer?.borderWidth = 1.0
        }
    }

    private func measuredTextWidth(for text: String) -> CGFloat {
        let font = textLabel.font ?? NSFont.systemFont(ofSize: 14, weight: .medium)
        let measured = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 12
        return max(Self.minTextWidth, min(Self.maxTextWidth, measured))
    }

    private func animateWidthIfNeeded(for text: String) {
        let targetTextWidth = measuredTextWidth(for: text)

        guard abs(targetTextWidth - currentTextWidth) > 2 else { return }
        currentTextWidth = targetTextWidth

        let targetFrame = centeredFrame(forTextWidth: targetTextWidth)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.resizeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    private static func totalWidth(forTextWidth textWidth: CGFloat) -> CGFloat {
        leftPadding + statusDotSize + dotToWaveformSpacing + WaveformView.preferredSize.width + interItemSpacing + textWidth + rightPadding
    }

    private func setStatusDot(color: NSColor, pulsing: Bool) {
        guard let dotLayer = statusDotView.layer else { return }
        dotLayer.removeAllAnimations()
        dotLayer.backgroundColor = color.cgColor
        dotLayer.shadowColor = color.cgColor
        dotLayer.opacity = 1.0

        if pulsing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1.0
            pulse.toValue = 0.30
            pulse.duration = 0.65
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dotLayer.add(pulse, forKey: "statusDotPulse")
        }
    }

    private func centeredFrame(forTextWidth textWidth: CGFloat) -> NSRect {
        let width = Self.totalWidth(forTextWidth: textWidth)
        let screen = activeScreen()
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = round(visibleFrame.midX - width / 2.0)
        let y = round(visibleFrame.minY + Self.bottomMargin)
        return NSRect(x: x, y: y, width: width, height: Self.panelHeight)
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
    }

    /// Computes a scale transform around the layer's visual center regardless of its anchorPoint.
    private func centeredScaleTransform(scale: CGFloat, for layer: CALayer) -> CATransform3D {
        let offsetX = (0.5 - layer.anchorPoint.x) * layer.bounds.width
        let offsetY = (0.5 - layer.anchorPoint.y) * layer.bounds.height
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, offsetX, offsetY, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -offsetX, -offsetY, 0)
        return t
    }
}

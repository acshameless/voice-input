import AppKit
import Foundation

/// Smooth envelope and bar-level calculator for the 5-bar real-time waveform.
public struct WaveformEnvelope {
    public static let barWeights: [Double] = [0.5, 0.8, 1.0, 0.75, 0.55]
    public static let attackRate: Double = 0.40
    public static let releaseRate: Double = 0.15
    public static let jitterRange: ClosedRange<Double> = -0.04...0.04

    public private(set) var smoothedLevel: Double = 0.0

    public init() {}

    /// Advances the envelope toward `targetLevel` (clamped to 0...1) using
    /// 40% attack when rising and 15% release when falling.
    @discardableResult
    public mutating func update(targetLevel: Double) -> Double {
        let clamped = max(0.0, min(1.0, targetLevel))
        let alpha = clamped > smoothedLevel ? Self.attackRate : Self.releaseRate
        smoothedLevel += (clamped - smoothedLevel) * alpha
        return smoothedLevel
    }

    /// Computes normalized [0.0, 1.0] heights for each of the 5 bars using
    /// the configured weights and ±4% per-bar jitter.
    public func barLevels(jitterGenerator: () -> Double = { Double.random(in: WaveformEnvelope.jitterRange) }) -> [Double] {
        Self.barWeights.map { weight in
            let weighted = smoothedLevel * weight
            let jitter = jitterGenerator()
            return max(0.0, min(1.0, weighted + jitter))
        }
    }

    public mutating func reset() {
        smoothedLevel = 0.0
    }
}

/// 44×32px 5-bar real-time audio RMS waveform view.
public final class WaveformView: NSView {
    public enum Mode {
        case recording
        case refining
    }

    public static let preferredSize = NSSize(width: 38, height: 26)

    private var envelope = WaveformEnvelope()
    private var currentInputRMS: Double = 0.0
    private var mode: Mode = .recording
    private var displayTimer: Timer?
    private var barLayers: [CALayer] = []
    private var refiningPhase: Double = 0.0

    private let barCount = 5
    private let barWidth: CGFloat = 4.5
    private let barSpacing: CGFloat = 3.5
    private let minBarHeight: CGFloat = 4.5
    private let maxBarHeight: CGFloat = 24.0

    private var currentAlpha: CGFloat = 0.92

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    public override var intrinsicContentSize: NSSize {
        Self.preferredSize
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBarColors(alpha: currentAlpha)
    }

    private func setupLayers() {
        wantsLayer = true
        layer?.masksToBounds = false

        let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barSpacing
        let startX = (Self.preferredSize.width - totalWidth) / 2.0

        for i in 0..<barCount {
            let bar = CALayer()
            bar.cornerRadius = barWidth / 2.0
            let x = startX + CGFloat(i) * (barWidth + barSpacing)
            let y = (Self.preferredSize.height - minBarHeight) / 2.0
            bar.frame = CGRect(x: x, y: y, width: barWidth, height: minBarHeight)
            layer?.addSublayer(bar)
            barLayers.append(bar)
        }
        updateBarColors(alpha: currentAlpha)
    }

    public func startAnimating() {
        stopAnimating()
        mode = .recording
        currentInputRMS = 0.0
        envelope.reset()
        refiningPhase = 0.0
        updateBarColors(alpha: 0.95)

        // 30 FPS halves GPU/CoreAnimation wakeups while keeping 5-bar envelope motion silky smooth
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        displayTimer = timer
    }

    public func stopAnimating() {
        displayTimer?.invalidate()
        displayTimer = nil
        currentInputRMS = 0.0
        envelope.reset()
        applyBarHeights(Array(repeating: minBarHeight, count: barCount))
    }

    public func setAudioLevel(_ normalizedRMS: Double) {
        currentInputRMS = max(0.0, min(1.0, normalizedRMS))
    }

    public func setMode(_ newMode: Mode) {
        mode = newMode
        switch newMode {
        case .recording:
            updateBarColors(alpha: 0.95)
        case .refining:
            updateBarColors(alpha: 0.55)
        }
    }

    private func tick() {
        switch mode {
        case .recording:
            envelope.update(targetLevel: currentInputRMS)
            let levels = envelope.barLevels()
            let heights = levels.map { level -> CGFloat in
                minBarHeight + CGFloat(level) * (maxBarHeight - minBarHeight)
            }
            applyBarHeights(heights)

        case .refining:
            // Respect Reduce Motion: hold calm static center-high silhouette when reduced motion is enabled
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let heights = WaveformEnvelope.barWeights.map { minBarHeight + CGFloat($0) * 10.0 }
                applyBarHeights(heights)
                return
            }
            refiningPhase += 0.09
            let heights: [CGFloat] = (0..<barCount).map { idx in
                let wave = 0.5 + 0.5 * sin(refiningPhase - Double(idx) * 0.65)
                return minBarHeight + CGFloat(wave) * 9.0
            }
            applyBarHeights(heights)
        }
    }

    private func applyBarHeights(_ heights: [CGFloat]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in barLayers.enumerated() where index < heights.count {
            let h = max(minBarHeight, min(maxBarHeight, heights[index]))
            let y = (bounds.height - h) / 2.0
            bar.frame = CGRect(x: bar.frame.origin.x, y: y, width: barWidth, height: h)
        }
        CATransaction.commit()
    }

    private func updateBarColors(alpha: CGFloat) {
        currentAlpha = alpha
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let baseColor = (mode == .recording) ? AtelierTheme.goldBright : AtelierTheme.gold
        let resolvedColor = baseColor.withAlphaComponent(alpha).cgColor
        for bar in barLayers {
            bar.backgroundColor = resolvedColor
        }
        CATransaction.commit()
    }
}

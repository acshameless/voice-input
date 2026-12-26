import AVFoundation
import Foundation

public enum PCMAudioRecorderError: LocalizedError {
    case invalidInputFormat
    case converterUnavailable
    case engineStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInputFormat:
            return "Audio input device format is invalid."
        case .converterUnavailable:
            return "Unable to initialize 16kHz PCM audio converter."
        case .engineStartFailed(let message):
            return "Audio capture failed: \(message)"
        }
    }
}

/// Low-latency, pre-warmed 16kHz mono 16-bit PCM recorder.
/// Keeps `AVAudioEngine` prepared on a high-priority background queue so key-down capture
/// never blocks the MainActor and avoids repeated CoreAudio HAL cold-starts.
public final class FastPCMAudioRecorder: @unchecked Sendable {
    public static let targetSampleRate: Double = 16_000

    private let audioQueue = DispatchQueue(label: "com.voiceinput.pcm.audio", qos: .userInteractive)
    private let stateQueue = DispatchQueue(label: "com.voiceinput.pcm.state")

    private var reusableEngine: AVAudioEngine?
    private var pcmSamples: [Int16] = []
    private var activeSessionID: UInt64 = 0
    private var isRecording = false

    public init() {}

    /// Pre-allocates and prepares the audio engine without activating microphone input.
    public func prewarm() {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            if self.reusableEngine == nil {
                let engine = AVAudioEngine()
                _ = engine.inputNode.outputFormat(forBus: 0)
                engine.prepare()
                self.reusableEngine = engine
            }
        }
    }

    /// Starts recording immediately from the caller's thread; hardware start runs on `.userInteractive` audioQueue.
    public func start(
        sessionID: UInt64,
        onAudioLevel: @escaping @Sendable (Double) -> Void,
        onError: @escaping @Sendable (Error) -> Void
    ) {
        stateQueue.sync {
            activeSessionID = sessionID
            isRecording = true
            pcmSamples.removeAll(keepingCapacity: true)
        }

        audioQueue.async { [weak self] in
            guard let self = self else { return }
            let stillActive: Bool = self.stateQueue.sync {
                self.activeSessionID == sessionID && self.isRecording
            }
            guard stillActive else { return }

            let engine = self.reusableEngine ?? AVAudioEngine()
            self.reusableEngine = engine

            if engine.isRunning {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            } else {
                engine.inputNode.removeTap(onBus: 0)
            }

            let inputNode = engine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                self.reusableEngine = nil
                self.failSession(sessionID, error: PCMAudioRecorderError.invalidInputFormat, onError: onError)
                return
            }

            guard let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: Self.targetSampleRate,
                channels: 1,
                interleaved: true
            ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
                self.failSession(sessionID, error: PCMAudioRecorderError.converterUnavailable, onError: onError)
                return
            }

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
                guard let self = self else { return }

                let level = SpeechRecognizerService.normalizedRMSLevel(from: buffer)
                DispatchQueue.main.async {
                    guard self.isSessionActive(sessionID) else { return }
                    onAudioLevel(level)
                }

                let ratio = Self.targetSampleRate / inputFormat.sampleRate
                let outCapacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
                guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
                    return
                }

                var consumed = false
                var convError: NSError?
                let status = converter.convert(to: converted, error: &convError) { _, outStatus in
                    if consumed {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    consumed = true
                    outStatus.pointee = .haveData
                    return buffer
                }

                guard status != .error, convError == nil,
                      let int16Data = converted.int16ChannelData?[0] else {
                    return
                }

                let count = Int(converted.frameLength)
                if count > 0 {
                    let slice = UnsafeBufferPointer(start: int16Data, count: count)
                    self.stateQueue.async {
                        guard self.activeSessionID == sessionID, self.isRecording else { return }
                        self.pcmSamples.append(contentsOf: slice)
                    }
                }
            }

            engine.prepare()
            do {
                try engine.start()
            } catch {
                inputNode.removeTap(onBus: 0)
                engine.stop()
                self.reusableEngine = nil
                self.failSession(sessionID, error: PCMAudioRecorderError.engineStartFailed(error.localizedDescription), onError: onError)
            }
        }
    }

    /// Stops recording without blocking the cooperative thread pool and returns captured 16kHz PCM samples.
    public func stop(sessionID: UInt64) async -> [Int16] {
        await withCheckedContinuation { continuation in
            audioQueue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(returning: [])
                    return
                }

                if let engine = self.reusableEngine {
                    engine.inputNode.removeTap(onBus: 0)
                    if engine.isRunning {
                        engine.stop()
                    }
                    engine.prepare()
                }

                let captured: [Int16] = self.stateQueue.sync {
                    guard self.activeSessionID == sessionID else { return [] }
                    self.isRecording = false
                    let copy = self.pcmSamples
                    self.pcmSamples.removeAll(keepingCapacity: true)
                    return copy
                }

                continuation.resume(returning: captured)
            }
        }
    }

    public func cancel(sessionID: UInt64? = nil) {
        let shouldStopHardware: Bool = stateQueue.sync {
            if let expected = sessionID, activeSessionID != expected {
                return false
            }
            activeSessionID &+= 1
            if activeSessionID == 0 { activeSessionID = 1 }
            isRecording = false
            pcmSamples.removeAll(keepingCapacity: true)
            return true
        }

        if shouldStopHardware {
            audioQueue.async { [weak self] in
                guard let self = self, let engine = self.reusableEngine else { return }
                engine.inputNode.removeTap(onBus: 0)
                if engine.isRunning {
                    engine.stop()
                }
                engine.prepare()
            }
        }
    }

    private func isSessionActive(_ sessionID: UInt64) -> Bool {
        stateQueue.sync {
            activeSessionID == sessionID && isRecording
        }
    }

    private func failSession(_ sessionID: UInt64, error: Error, onError: @escaping @Sendable (Error) -> Void) {
        let shouldNotify: Bool = stateQueue.sync {
            guard activeSessionID == sessionID, isRecording else { return false }
            isRecording = false
            pcmSamples.removeAll(keepingCapacity: true)
            return true
        }
        if shouldNotify {
            DispatchQueue.main.async {
                onError(error)
            }
        }
    }
}

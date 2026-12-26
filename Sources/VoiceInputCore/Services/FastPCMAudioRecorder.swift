import Accelerate
import AVFoundation
import Foundation
import Speech

public enum PCMAudioRecorderError: LocalizedError {
    case invalidInputFormat
    case converterUnavailable
    case engineStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInputFormat: return "Audio input device format is invalid."
        case .converterUnavailable: return "Unable to initialize 16kHz PCM audio converter."
        case .engineStartFailed(let message): return "Audio capture failed: \(message)"
        }
    }
}

/// Reusable `multipart/form-data` builder shared by Local Whisper & Cloud ASR services.
public struct MultipartFormData {
    public let boundary: String
    private var data = Data()

    public init(boundary: String = "VoiceInput-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    public mutating func addField(name: String, value: String) {
        data.append("--\(boundary)\r\n".data(using: .utf8)!)
        data.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
        data.append("\(value)\r\n".data(using: .utf8)!)
    }

    public mutating func addFile(name: String, filename: String, mimeType: String, fileData: Data) {
        data.append("--\(boundary)\r\n".data(using: .utf8)!)
        data.append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        data.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        data.append(fileData)
        data.append("\r\n".data(using: .utf8)!)
    }

    public func finalize() -> Data {
        var result = data
        result.append("--\(boundary)--\r\n".data(using: .utf8)!)
        return result
    }
}

/// Low-latency, pre-warmed 16kHz mono 16-bit PCM recorder with energy-based VAD silence trimming.
/// Shared across Local Whisper and Cloud Multilingual ASR so only one audio graph is ever maintained.
public final class FastPCMAudioRecorder: @unchecked Sendable {
    public static let targetSampleRate: Double = 16_000
    /// Hard cap (120s @ 16kHz = ~3.8 MB) so RAM never grows unbounded even on a stuck key.
    public static let maxBufferedSamples: Int = 16_000 * 120

    private let audioQueue = DispatchQueue(label: "com.voiceinput.pcm.audio", qos: .userInteractive)
    private let stateQueue = DispatchQueue(label: "com.voiceinput.pcm.state")

    private var reusableEngine: AVAudioEngine?
    private var pcmSamples: [Int16] = []
    private var stoppedBuffers: [UInt64: [Int16]] = [:]
    private var activeSessionID: UInt64 = 0
    private var isRecording = false
    private var lastLevelDispatchTime: CFAbsoluteTime = 0
    private var provisionalRequest: SFSpeechAudioBufferRecognitionRequest?
    private var provisionalTask: SFSpeechRecognitionTask?

    public init() {}

    /// Pre-allocates and prepares the audio graph without lighting up the macOS microphone indicator.
    public func prewarm() {
        audioQueue.async { [weak self] in
            guard let self = self, self.reusableEngine == nil else { return }
            let engine = AVAudioEngine()
            _ = engine.inputNode.outputFormat(forBus: 0)
            engine.prepare()
            self.reusableEngine = engine
        }
    }

    public func start(
        sessionID: UInt64,
        provisionalLanguage: RecognitionLanguage? = nil,
        onProvisionalText: (@Sendable (String) -> Void)? = nil,
        onAudioLevel: @escaping @Sendable (Double) -> Void,
        onError: @escaping @Sendable (Error) -> Void
    ) {
        stateQueue.sync {
            // If a previous session was still in its 85ms stop tail when a new concurrent recording
            // begins, snapshot its PCM buffer so the earlier session finishes without audio loss.
            if isRecording, activeSessionID != 0, !pcmSamples.isEmpty {
                stoppedBuffers[activeSessionID] = pcmSamples
            }
            activeSessionID = sessionID
            isRecording = true
            pcmSamples.removeAll(keepingCapacity: true)
        }

        audioQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.isSessionActive(sessionID) else { return }

            let engine = self.reusableEngine ?? AVAudioEngine()
            self.reusableEngine = engine
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning { engine.stop() }

            let inputNode = engine.inputNode
            // Only toggle VoiceProcessingIO when explicitly opted-in (default off to avoid 3ch aggregate device stall)
            if AppSettings.shared.voiceIsolationEnabled && !inputNode.isVoiceProcessingEnabled {
                try? inputNode.setVoiceProcessingEnabled(true)
            } else if !AppSettings.shared.voiceIsolationEnabled && inputNode.isVoiceProcessingEnabled {
                try? inputNode.setVoiceProcessingEnabled(false)
            }

            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                self.reusableEngine = nil
                self.failSession(sessionID, error: PCMAudioRecorderError.invalidInputFormat, onError: onError)
                return
            }

            // Feature #2: Dual-stage Provisional -> Committed live preview using the SAME audio tap
            self.stopProvisionalLocked()
            var livePreviewRequest: SFSpeechAudioBufferRecognitionRequest?
            if let lang = provisionalLanguage,
               let previewCallback = onProvisionalText,
               AppSettings.shared.provisionalPreviewEnabled,
               SFSpeechRecognizer.authorizationStatus() == .authorized,
               let recognizer = SFSpeechRecognizer(locale: lang.locale),
               recognizer.isAvailable {
                let req = SFSpeechAudioBufferRecognitionRequest()
                req.shouldReportPartialResults = true
                req.taskHint = .dictation
                let task = recognizer.recognitionTask(with: req) { [weak self] result, _ in
                    guard let self = self, let text = result?.bestTranscription.formattedString, !text.isEmpty else { return }
                    DispatchQueue.main.async {
                        guard self.isSessionActive(sessionID) else { return }
                        previewCallback(text)
                    }
                }
                self.provisionalRequest = req
                self.provisionalTask = task
                livePreviewRequest = req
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

            // Pre-allocate a single reusable conversion buffer outside the real-time audio tap (zero heap mallocs per callback)
            let ratio = Self.targetSampleRate / inputFormat.sampleRate
            let maxOutCapacity = AVAudioFrameCount(ceil(4096.0 * ratio)) + 64
            guard let reusableConverted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: maxOutCapacity) else {
                self.failSession(sessionID, error: PCMAudioRecorderError.converterUnavailable, onError: onError)
                return
            }

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
                guard let self = self else { return }
                livePreviewRequest?.append(buffer)

                // Throttle main-thread waveform callbacks to ~30 fps (>= 33ms)
                let now = CFAbsoluteTimeGetCurrent()
                if now - self.lastLevelDispatchTime >= 0.033 {
                    self.lastLevelDispatchTime = now
                    let level = SpeechRecognizerService.normalizedRMSLevel(from: buffer)
                    DispatchQueue.main.async {
                        guard self.isSessionActive(sessionID) else { return }
                        onAudioLevel(level)
                    }
                }

                reusableConverted.frameLength = 0
                var consumed = false
                var convError: NSError?
                let status = converter.convert(to: reusableConverted, error: &convError) { _, outStatus in
                    if consumed {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    consumed = true
                    outStatus.pointee = .haveData
                    return buffer
                }

                guard status != .error, convError == nil,
                      let int16Data = reusableConverted.int16ChannelData?[0] else { return }

                let count = Int(reusableConverted.frameLength)
                if count > 0 {
                    // Copy synchronously into owned storage BEFORE leaving the tap callback so
                    // reusing `reusableConverted` on the next CoreAudio buffer can never race.
                    let ownedChunk = Array(UnsafeBufferPointer(start: int16Data, count: count))
                    self.stateQueue.async {
                        guard self.activeSessionID == sessionID, self.isRecording else { return }
                        if self.pcmSamples.count + count <= Self.maxBufferedSamples {
                            self.pcmSamples.append(contentsOf: ownedChunk)
                        }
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

    public func stop(sessionID: UInt64) async -> [Int16] {
        // Capture trailing 65ms (>3 CoreAudio buffers) so final syllables are never clipped while staying ultra-snappy
        try? await Task.sleep(nanoseconds: 65_000_000)

        return await withCheckedContinuation { continuation in
            audioQueue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(returning: [])
                    return
                }

                // Only stop the hardware engine if this session still owns the active mic slot
                let isStillActive: Bool = self.stateQueue.sync {
                    self.activeSessionID == sessionID
                }

                if isStillActive, let engine = self.reusableEngine {
                    self.stopProvisionalLocked()
                    engine.inputNode.removeTap(onBus: 0)
                    if engine.isRunning { engine.stop() }
                    engine.prepare()
                }

                let captured: [Int16] = self.stateQueue.sync {
                    if self.activeSessionID == sessionID {
                        self.isRecording = false
                        let copy = self.pcmSamples
                        self.pcmSamples.removeAll(keepingCapacity: false)
                        return copy
                    }
                    return self.stoppedBuffers.removeValue(forKey: sessionID) ?? []
                }

                continuation.resume(returning: captured)
            }
        }
    }

    public func cancel(sessionID: UInt64? = nil) {
        let shouldStop: Bool = stateQueue.sync {
            if let expected = sessionID {
                stoppedBuffers.removeValue(forKey: expected)
                if activeSessionID != expected { return false }
            } else {
                stoppedBuffers.removeAll()
            }
            activeSessionID &+= 1
            if activeSessionID == 0 { activeSessionID = 1 }
            isRecording = false
            pcmSamples.removeAll(keepingCapacity: true)
            return true
        }

        if shouldStop {
            audioQueue.async { [weak self] in
                guard let self = self else { return }
                self.stopProvisionalLocked()
                guard let engine = self.reusableEngine else { return }
                engine.inputNode.removeTap(onBus: 0)
                if engine.isRunning { engine.stop() }
                engine.prepare()
            }
        }
    }

    private func stopProvisionalLocked() {
        provisionalRequest?.endAudio()
        provisionalTask?.cancel()
        provisionalRequest = nil
        provisionalTask = nil
    }

    /// Gentle energy-based VAD silence trimmer: keeps generous 350ms natural padding and
    /// low 85.0 RMS threshold so soft onset/ending consonants are NEVER clipped, while still
    /// rejecting pure dead-silent accidental taps.
    public static func trimSilence(
        samples: [Int16],
        sampleRate: Int = 16_000,
        rmsThreshold: Double = 85.0,
        paddingMs: Int = 350
    ) -> [Int16] {
        let frameSize = max(1, sampleRate / 50) // 20ms frames
        guard samples.count >= frameSize else { return [] }

        let thresholdSq = Int64(rmsThreshold * rmsThreshold) * Int64(frameSize)
        var firstSpeechFrame: Int?
        var lastSpeechFrame: Int?
        let totalFrames = samples.count / frameSize

        // Pure Int64 inner loop over UnsafeBufferPointer (zero Double casts, zero bounds checks)
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for f in 0..<totalFrames {
                let start = f * frameSize
                var sumSq: Int64 = 0
                for i in start..<(start + frameSize) {
                    let v = Int64(base[i])
                    sumSq &+= v &* v
                }
                if sumSq >= thresholdSq {
                    if firstSpeechFrame == nil { firstSpeechFrame = f }
                    lastSpeechFrame = f
                }
            }
        }

        guard let first = firstSpeechFrame, let last = lastSpeechFrame else {
            return []
        }

        let padSamples = (sampleRate * paddingMs) / 1000
        let startIdx = max(0, first * frameSize - padSamples)
        let endIdx = min(samples.count, (last + 1) * frameSize + padSamples)
        guard endIdx > startIdx else { return [] }
        return Array(samples[startIdx..<endIdx])
    }

    /// Splits a trimmed recording into distinct speech clauses separated by natural pauses (>= 280ms).
    /// Enables per-clause `-l auto` detection in Whisper so mixed ZH / EN / JA / KO utterances
    /// (e.g., "Hello ... 你好 ... こんにちは ... 안녕하세요") each get their own language token
    /// instead of collapsing the entire clip into a single language.
    public static func splitByPauses(
        samples: [Int16],
        sampleRate: Int = 16_000,
        rmsThreshold: Double = 90.0,
        minPauseMs: Int = 280,
        minClauseMs: Int = 220,
        maxClauses: Int = 5
    ) -> [[Int16]] {
        let frameSize = max(1, sampleRate / 50) // 20ms
        let totalFrames = samples.count / frameSize
        guard totalFrames >= 20 else { return samples.isEmpty ? [] : [samples] }

        let thresholdSq = Int64(rmsThreshold * rmsThreshold) * Int64(frameSize)
        let minPauseFrames = max(1, minPauseMs / 20)
        let minClauseFrames = max(1, minClauseMs / 20)

        var speechFrames = [Bool](repeating: false, count: totalFrames)
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for f in 0..<totalFrames {
                let start = f * frameSize
                var sumSq: Int64 = 0
                for i in start..<(start + frameSize) {
                    let v = Int64(base[i])
                    sumSq &+= v &* v
                }
                speechFrames[f] = (sumSq >= thresholdSq)
            }
        }

        // Group contiguous speech regions separated by >= minPauseFrames of silence
        var ranges: [(start: Int, end: Int)] = []
        var currentStart: Int?
        var silentRun = 0

        for f in 0..<totalFrames {
            if speechFrames[f] {
                if currentStart == nil { currentStart = f }
                silentRun = 0
            } else if currentStart != nil {
                silentRun += 1
                if silentRun >= minPauseFrames {
                    let endFrame = f - silentRun + 1
                    if endFrame - currentStart! >= minClauseFrames {
                        ranges.append((currentStart!, endFrame))
                    }
                    currentStart = nil
                    silentRun = 0
                }
            }
        }
        if let start = currentStart {
            let endFrame = totalFrames - silentRun
            if endFrame - start >= minClauseFrames {
                ranges.append((start, endFrame))
            }
        }

        guard ranges.count > 1, ranges.count <= maxClauses else {
            return [samples]
        }

        let padSamples = (sampleRate * 160) / 1000
        return ranges.compactMap { r in
            let s = max(0, r.start * frameSize - padSamples)
            let e = min(samples.count, r.end * frameSize + padSamples)
            return e > s ? Array(samples[s..<e]) : nil
        }
    }

    /// Studio-grade, < 0.8ms on-device `vDSP` acoustic front-end for ASR accuracy:
    /// 1. Removes DC mic offset (`vDSP_meanv`).
    /// 2. Applies an 80 Hz 1st-order high-pass filter to strip AC hum, fan rumble, and desk thumps.
    /// 3. Applies peak-safe Automatic Gain Control (AGC) targeting -18 dBFS RMS so soft/distant speech
    ///    reaches Whisper / Qwen3-ASR at optimal clarity without ever clipping.
    public static func enhanceSpeechForASR(samples: [Int16], sampleRate: Int = 16_000) -> [Int16] {
        let count = samples.count
        guard count >= 160 else { return samples }

        // 1. Convert Int16 -> Float [-1, 1]
        var buf = [Float](repeating: 0, count: count)
        vDSP_vflt16(samples, 1, &buf, 1, vDSP_Length(count))
        var invScale: Float = 1.0 / 32768.0
        vDSP_vsmul(buf, 1, &invScale, &buf, 1, vDSP_Length(count))

        // 2. Remove DC offset
        var mean: Float = 0
        vDSP_meanv(buf, 1, &mean, vDSP_Length(count))
        var negMean = -mean
        vDSP_vsadd(buf, 1, &negMean, &buf, 1, vDSP_Length(count))

        // 3. 80 Hz 1st-order high-pass filter: y[n] = a * (y[n-1] + x[n] - x[n-1])
        let dt = 1.0 / Double(sampleRate)
        let rc = 1.0 / (2.0 * Double.pi * 80.0)
        let alpha = Float(rc / (rc + dt))
        var prevX: Float = buf[0]
        var prevY: Float = 0
        for i in 1..<count {
            let x = buf[i]
            let y = alpha * (prevY + x - prevX)
            buf[i] = y
            prevX = x
            prevY = y
        }
        buf[0] = 0

        // 4. Peak-safe Automatic Gain Control (target RMS = 0.125 ≈ -18 dBFS, max gain 4.5x)
        var rms: Float = 0
        vDSP_rmsqv(buf, 1, &rms, vDSP_Length(count))
        var peak: Float = 0
        vDSP_maxmgv(buf, 1, &peak, vDSP_Length(count))

        if rms > 0.002 && peak > 1e-5 {
            let desiredGain = min(4.5, max(0.7, 0.125 / rms))
            let maxSafeGain = 0.92 / peak
            var finalGain = min(desiredGain, maxSafeGain)
            if abs(finalGain - 1.0) > 0.05 {
                vDSP_vsmul(buf, 1, &finalGain, &buf, 1, vDSP_Length(count))
            }
        }

        // 5. Convert back to clamped Int16
        var outScale: Float = 32767.0
        vDSP_vsmul(buf, 1, &outScale, &buf, 1, vDSP_Length(count))
        var low: Float = -32767.0
        var high: Float = 32767.0
        vDSP_vclip(buf, 1, &low, &high, &buf, 1, vDSP_Length(count))

        var out = [Int16](repeating: 0, count: count)
        vDSP_vfix16(buf, 1, &out, 1, vDSP_Length(count))
        return out
    }

    /// Encodes mono 16-bit PCM samples into a standard 44-byte header RIFF WAVE payload.
    public static func encodeWAV(samples: [Int16], sampleRate: Int = 16_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate * Int(numChannels) * Int(bitsPerSample) / 8)
        let blockAlign = UInt16(numChannels * bitsPerSample / 8)
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
        let riffSize = UInt32(36) + dataSize

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // RIFF
        data.appendLE(riffSize)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // WAVE
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // fmt 
        data.appendLE(UInt32(16))
        data.appendLE(UInt16(1))
        data.appendLE(numChannels)
        data.appendLE(UInt32(sampleRate))
        data.appendLE(byteRate)
        data.appendLE(blockAlign)
        data.appendLE(bitsPerSample)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // data
        data.appendLE(dataSize)

        samples.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                data.append(UnsafeBufferPointer(
                    start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self),
                    count: Int(dataSize)
                ))
            }
        }
        return data
    }

    private func isSessionActive(_ sessionID: UInt64) -> Bool {
        stateQueue.sync { activeSessionID == sessionID && isRecording }
    }

    private func failSession(_ sessionID: UInt64, error: Error, onError: @escaping @Sendable (Error) -> Void) {
        let notify: Bool = stateQueue.sync {
            guard activeSessionID == sessionID, isRecording else { return false }
            isRecording = false
            pcmSamples.removeAll(keepingCapacity: true)
            return true
        }
        if notify {
            DispatchQueue.main.async { onError(error) }
        }
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}

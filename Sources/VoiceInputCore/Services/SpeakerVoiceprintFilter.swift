import Accelerate
import Foundation

/// Lightweight, 100% on-device acoustic speaker voiceprint engine powered by Apple Accelerate (`vDSP`).
/// Extracts a volume-invariant 18-dimensional spectral-prosodic fingerprint (16 log-spaced vocal-tract
/// formant bands from 100 Hz – 4000 Hz + pitch proxy + spectral centroid) in < 2ms with zero ML models.
/// Learns the primary speaker's voice over time and filters out interrupting background speakers.
public enum SpeakerVoiceprintFilter {
    public static let vectorDimension = 18
    private static let fftSize = 512
    private static let log2N = vDSP_Length(9) // 2^9 = 512

    // 16 log-spaced frequency band edges (Hz) spanning human vocal formants (100 Hz .. 4000 Hz)
    private static let bandEdgesHz: [Double] = [
        100, 130, 170, 220, 285, 370, 480, 620,
        800, 1030, 1330, 1720, 2220, 2870, 3400, 4000
    ]

    /// Extracts an L2-normalized 18-D voiceprint vector from 16kHz mono Int16 PCM samples.
    /// Returns `nil` if the clip is too short or silent.
    public static func extractVector(from samples: [Int16], sampleRate: Int = 16_000) -> [Float]? {
        guard samples.count >= fftSize else { return nil }

        // Convert to Float [-1, 1]
        var floatSamples = [Float](repeating: 0, count: samples.count)
        vDSP_vflt16(samples, 1, &floatSamples, 1, vDSP_Length(samples.count))
        var scale: Float = 1.0 / 32768.0
        vDSP_vsmul(floatSamples, 1, &scale, &floatSamples, 1, vDSP_Length(samples.count))

        guard let fftSetup = vDSP_create_fftsetup(log2N, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        let halfN = fftSize / 2
        let hop = fftSize // non-overlapping 32ms frames for ultra-fast CPU (< 1ms)
        let numFrames = max(1, (samples.count - fftSize) / hop + 1)

        var bandAccum = [Float](repeating: 0, count: 16)
        var centroidAccum: Float = 0
        var zcrAccum: Float = 0
        var voicedFrames = 0

        var realBuf = [Float](repeating: 0, count: halfN)
        var imagBuf = [Float](repeating: 0, count: halfN)
        var windowed = [Float](repeating: 0, count: fftSize)
        var magnitudes = [Float](repeating: 0, count: halfN)

        let binHz = Double(sampleRate) / Double(fftSize)

        for frameIdx in 0..<numFrames {
            let offset = frameIdx * hop
            guard offset + fftSize <= floatSamples.count else { break }

            // Frame energy check (skip unvoiced silence frames)
            var frameRMS: Float = 0
            floatSamples.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress! + offset, 1, &frameRMS, vDSP_Length(fftSize))
            }
            if frameRMS < 0.008 { continue }
            voicedFrames += 1

            // Zero-crossing rate (prosodic pitch/fricative proxy)
            var crossings = 0
            for i in (offset + 1)..<(offset + fftSize) {
                if (floatSamples[i] >= 0) != (floatSamples[i - 1] >= 0) {
                    crossings += 1
                }
            }
            zcrAccum += Float(crossings) / Float(fftSize)

            // Apply Hann window & run real FFT
            floatSamples.withUnsafeBufferPointer { ptr in
                vDSP_vmul(ptr.baseAddress! + offset, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
            }

            realBuf.withUnsafeMutableBufferPointer { realPtr in
                imagBuf.withUnsafeMutableBufferPointer { imagPtr in
                    var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                    windowed.withUnsafeBufferPointer { winPtr in
                        winPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cpx in
                            vDSP_ctoz(cpx, 2, &split, 1, vDSP_Length(halfN))
                        }
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, log2N, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(halfN))
                }
            }

            // Accumulate 16 log-spaced formant band energies + spectral centroid
            var totalMag: Float = 1e-6
            var weightedBin: Float = 0
            for b in 1..<halfN {
                let m = sqrt(max(magnitudes[b], 0))
                totalMag += m
                weightedBin += Float(b) * m
            }
            centroidAccum += (weightedBin / totalMag) / Float(halfN)

            for band in 0..<16 {
                let lowHz = band == 0 ? 80.0 : bandEdgesHz[band - 1]
                let highHz = bandEdgesHz[band]
                let lowBin = max(1, Int(floor(lowHz / binHz)))
                let highBin = min(halfN - 1, max(lowBin, Int(ceil(highHz / binHz))))
                var bandEnergy: Float = 0
                for b in lowBin...highBin {
                    bandEnergy += magnitudes[b]
                }
                bandAccum[band] += log1p(bandEnergy / Float(highBin - lowBin + 1) * 100.0)
            }
        }

        guard voicedFrames >= 2 else { return nil }

        let invFrames = 1.0 / Float(voicedFrames)
        var vector = [Float](repeating: 0, count: vectorDimension)
        for i in 0..<16 {
            vector[i] = bandAccum[i] * invFrames
        }
        vector[16] = (centroidAccum * invFrames) * 4.0
        vector[17] = (zcrAccum * invFrames) * 4.0

        return l2Normalize(vector)
    }

    /// Cosine similarity in [-1, 1] between two L2-normalized voiceprint vectors.
    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        vDSP_dotpr(a, 1, b, 1, &dot, vDSP_Length(a.count))
        return dot
    }

    /// Updates a stored voiceprint vector via Exponential Moving Average and re-normalizes.
    public static func blend(existing: [Float]?, sample: [Float], alpha: Float = 0.14) -> [Float] {
        guard let existing = existing, existing.count == sample.count else {
            return l2Normalize(sample)
        }
        var blended = [Float](repeating: 0, count: sample.count)
        let keep = 1.0 - alpha
        for i in 0..<sample.count {
            blended[i] = existing[i] * keep + sample[i] * alpha
        }
        return l2Normalize(blended)
    }

    /// Filters multi-clause speech segments against the enrolled primary speaker's voiceprint.
    /// Drops segments that belong to an interrupting background speaker (low cosine similarity
    /// or much weaker off-axis energy), while failing open to keep the best segment if the user's
    /// own voice temporarily shifts (e.g. cold or new microphone).
    public static func filterClauses(
        _ clauses: [[Int16]],
        referenceVoiceprint: [Float],
        similarityThreshold: Float = 0.80
    ) -> [[Int16]] {
        guard clauses.count > 1, referenceVoiceprint.count == vectorDimension else {
            return clauses
        }

        var scored: [(clause: [Int16], sim: Float, rms: Double)] = []
        var maxRMS: Double = 1.0

        for clause in clauses {
            let rms = clauseRMS(clause)
            maxRMS = max(maxRMS, rms)
            let sim: Float
            if let vec = extractVector(from: clause) {
                sim = cosineSimilarity(vec, referenceVoiceprint)
            } else {
                sim = 1.0
            }
            scored.append((clause, sim, rms))
        }

        let kept = scored.filter { item in
            let isStrongEnough = item.rms >= (maxRMS * 0.30)
            return item.sim >= similarityThreshold && isStrongEnough
        }.map(\.clause)

        if !kept.isEmpty {
            return kept
        }
        // Fail-open: never return empty when user spoke; keep the single highest-matching clause
        if let best = scored.max(by: { $0.sim < $1.sim }) {
            return [best.clause]
        }
        return clauses
    }

    private static func clauseRMS(_ samples: [Int16]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sumSq: Int64 = 0
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for i in 0..<samples.count {
                let v = Int64(base[i])
                sumSq &+= v &* v
            }
        }
        return sqrt(Double(sumSq) / Double(samples.count))
    }

    private static func l2Normalize(_ v: [Float]) -> [Float] {
        var sumSq: Float = 0
        vDSP_svesq(v, 1, &sumSq, vDSP_Length(v.count))
        let norm = sqrt(sumSq)
        guard norm > 1e-6 else { return v }
        var invNorm = 1.0 / norm
        var out = [Float](repeating: 0, count: v.count)
        vDSP_vsmul(v, 1, &invNorm, &out, 1, vDSP_Length(v.count))
        return out
    }
}

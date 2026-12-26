using System.IO;
using NAudio.Wave;

namespace VoiceInput.Services;

/// <summary>
/// Captures 16kHz mono 16-bit PCM audio via NAudio, computes real-time RMS levels for the
/// 5-bar waveform, trims leading/trailing silence (VAD), and encodes a standard RIFF WAV buffer.
/// </summary>
public sealed class AudioCaptureService : IDisposable
{
    public const int TargetSampleRate = 16_000;
    public const int MaxBufferedSamples = TargetSampleRate * 120; // 120s hard cap

    public event Action<double>? OnAudioLevel;

    private readonly object _lock = new();
    private WaveInEvent? _waveIn;
    private readonly List<short> _samples = new(capacity: 16_000 * 10);
    private bool _isRecording;

    public void Start()
    {
        lock (_lock)
        {
            StopLocked();
            _samples.Clear();
            _waveIn = new WaveInEvent
            {
                WaveFormat = new WaveFormat(TargetSampleRate, 16, 1),
                BufferMilliseconds = 32
            };
            _waveIn.DataAvailable += HandleDataAvailable;
            _waveIn.StartRecording();
            _isRecording = true;
        }
    }

    /// Atomically snapshots and stops the current recording session synchronously on the caller's thread
    /// so an immediate subsequent hotkey press never clobbers or steals samples from this session.
    public short[] StopAndCaptureRaw()
    {
        lock (_lock)
        {
            var raw = _samples.ToArray();
            StopLocked();
            _samples.Clear();
            return raw;
        }
    }

    public short[] StopAndTrim() => TrimSilence(StopAndCaptureRaw());

    public void Cancel()
    {
        lock (_lock)
        {
            StopLocked();
            _samples.Clear();
        }
    }

    private void StopLocked()
    {
        _isRecording = false;
        if (_waveIn != null)
        {
            _waveIn.DataAvailable -= HandleDataAvailable;
            try { _waveIn.StopRecording(); } catch { }
            _waveIn.Dispose();
            _waveIn = null;
        }
    }

    private void HandleDataAvailable(object? sender, WaveInEventArgs e)
    {
        int sampleCount = e.BytesRecorded / 2;
        if (sampleCount <= 0) return;

        double sumSq = 0;
        lock (_lock)
        {
            if (!_isRecording) return;
            for (int i = 0; i < e.BytesRecorded; i += 2)
            {
                short sample = BitConverter.ToInt16(e.Buffer, i);
                if (_samples.Count < MaxBufferedSamples)
                {
                    _samples.Add(sample);
                }
                double norm = sample / 32768.0;
                sumSq += norm * norm;
            }
        }

        double rms = Math.Sqrt(sumSq / sampleCount);
        double db = 20.0 * Math.Log10(Math.Max(rms, 1e-6));
        double level = Math.Clamp((db + 52.0) / 40.0, 0.0, 1.0);
        OnAudioLevel?.Invoke(level);
    }

    /// <summary>
    /// Fast integer-arithmetic VAD silence trimmer preserving 350ms natural padding.
    /// </summary>
    public static short[] TrimSilence(short[] samples, double rmsThreshold = 85.0, int paddingMs = 350)
    {
        int frameSize = TargetSampleRate / 50; // 20ms
        if (samples.Length < frameSize) return Array.Empty<short>();

        long thresholdSq = (long)(rmsThreshold * rmsThreshold) * frameSize;
        int firstSpeech = -1, lastSpeech = -1;
        int totalFrames = samples.Length / frameSize;
        for (int f = 0; f < totalFrames; f++)
        {
            int start = f * frameSize;
            long sumSq = 0;
            for (int i = 0; i < frameSize; i++)
            {
                long v = samples[start + i];
                sumSq += v * v;
            }
            if (sumSq >= thresholdSq)
            {
                if (firstSpeech < 0) firstSpeech = f;
                lastSpeech = f;
            }
        }

        if (firstSpeech < 0) return Array.Empty<short>();

        int pad = (TargetSampleRate * paddingMs) / 1000;
        int startIdx = Math.Max(0, firstSpeech * frameSize - pad);
        int endIdx = Math.Min(samples.Length, (lastSpeech + 1) * frameSize + pad);
        return samples[startIdx..endIdx];
    }

    public static byte[] EncodeWav(short[] samples, int sampleRate = TargetSampleRate)
    {
        using var ms = new MemoryStream(44 + samples.Length * 2);
        using var writer = new BinaryWriter(ms);
        int dataSize = samples.Length * 2;
        writer.Write("RIFF"u8);
        writer.Write(36 + dataSize);
        writer.Write("WAVE"u8);
        writer.Write("fmt "u8);
        writer.Write(16);
        writer.Write((short)1);
        writer.Write((short)1);
        writer.Write(sampleRate);
        writer.Write(sampleRate * 2);
        writer.Write((short)2);
        writer.Write((short)16);
        writer.Write("data"u8);
        writer.Write(dataSize);
        foreach (var s in samples) writer.Write(s);
        return ms.ToArray();
    }

    public void Dispose() => Cancel();
}

using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using VoiceInput.Models;

namespace VoiceInput.Services;

/// <summary>
/// Unified Windows ASR engine supporting Top 3 benchmark models:
/// #1 Qwen3-ASR (Alibaba DashScope), #2 Local Whisper Large v3 Turbo (whisper-cli.exe),
/// and #3 Ultra-Fast Cloud (SiliconFlow SenseVoiceSmall / Groq / OpenAI / Custom).
/// </summary>
public sealed class ASRService
{
    public const string LocalModelFilename = "ggml-large-v3-turbo-q5_0.bin";
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(25) };

    public static string LocalModelPath => Path.Combine(AppSettings.ModelsDir, LocalModelFilename);

    public static bool IsLocalModelInstalled()
    {
        if (!File.Exists(LocalModelPath)) return false;
        return new FileInfo(LocalModelPath).Length >= 250_000_000;
    }

    public static string? FindWhisperCli()
    {
        var baseDir = AppContext.BaseDirectory;
        var candidates = new[]
        {
            Path.Combine(baseDir, "whisper-cli.exe"),
            Path.Combine(AppSettings.AppDataDir, "whisper-cli.exe"),
            "whisper-cli.exe"
        };
        foreach (var path in candidates)
        {
            if (File.Exists(path)) return path;
        }
        return null;
    }

    public static string GetDownloadUrl(ModelDownloadSource source) => source switch
    {
        ModelDownloadSource.ModelScope => $"https://modelscope.cn/models/iceCream2025/whisper.cpp/resolve/master/{LocalModelFilename}",
        ModelDownloadSource.HFMirror => $"https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main/{LocalModelFilename}",
        ModelDownloadSource.HuggingFace => $"https://huggingface.co/ggerganov/whisper.cpp/resolve/main/{LocalModelFilename}",
        _ => $"https://modelscope.cn/models/iceCream2025/whisper.cpp/resolve/master/{LocalModelFilename}"
    };

    public async Task DownloadLocalModelAsync(
        ModelDownloadSource source,
        IProgress<(double progress, double receivedMB, double totalMB)> progress,
        CancellationToken ct)
    {
        Directory.CreateDirectory(AppSettings.ModelsDir);
        var sources = source switch
        {
            ModelDownloadSource.ModelScope => new[] { ModelDownloadSource.ModelScope, ModelDownloadSource.HFMirror, ModelDownloadSource.HuggingFace },
            ModelDownloadSource.HFMirror => new[] { ModelDownloadSource.HFMirror, ModelDownloadSource.ModelScope, ModelDownloadSource.HuggingFace },
            _ => new[] { ModelDownloadSource.HuggingFace, ModelDownloadSource.HFMirror, ModelDownloadSource.ModelScope }
        };

        Exception? lastError = null;
        foreach (var src in sources)
        {
            var tempPath = LocalModelPath + ".download";
            try
            {
                using var dlHttp = new HttpClient { Timeout = TimeSpan.FromMinutes(30) };
                using var resp = await dlHttp.GetAsync(GetDownloadUrl(src), HttpCompletionOption.ResponseHeadersRead, ct);
                resp.EnsureSuccessStatusCode();

                long total = resp.Content.Headers.ContentLength ?? 574_000_000L;
                await using var input = await resp.Content.ReadAsStreamAsync(ct);
                await using (var output = File.Create(tempPath))
                {
                    var buffer = new byte[81920];
                    long received = 0;
                    int read;
                    while ((read = await input.ReadAsync(buffer, ct)) > 0)
                    {
                        await output.WriteAsync(buffer.AsMemory(0, read), ct);
                        received += read;
                        progress.Report((Math.Clamp((double)received / total, 0, 0.99), received / 1_048_576.0, total / 1_048_576.0));
                    }
                }

                if (File.Exists(LocalModelPath)) File.Delete(LocalModelPath);
                File.Move(tempPath, LocalModelPath);
                progress.Report((1.0, total / 1_048_576.0, total / 1_048_576.0));
                return;
            }
            catch (OperationCanceledException)
            {
                if (File.Exists(tempPath)) File.Delete(tempPath);
                throw;
            }
            catch (Exception ex)
            {
                if (File.Exists(tempPath)) File.Delete(tempPath);
                lastError = ex;
            }
        }
        throw lastError ?? new InvalidOperationException("Failed to download model from all mirrors.");
    }

    public async Task<string> TranscribeAsync(byte[] wavData, AppSettings settings, CancellationToken ct = default)
    {
        if (settings.Engine == ASREngine.LocalWhisper)
        {
            return await TranscribeLocalWhisperAsync(wavData, settings, ct);
        }
        return await TranscribeCloudAsync(wavData, settings.AsrBaseUrl, settings.GetAsrApiKey(), settings.AsrModel, settings.LanguageCode, ct);
    }

    public async Task<string> TestCloudConnectionAsync(string baseUrl, string apiKey, string model, CancellationToken ct = default)
    {
        var silentWav = AudioCaptureService.EncodeWav(new short[4000]);
        try
        {
            var text = await TranscribeCloudAsync(silentWav, baseUrl, apiKey, model, "auto", ct);
            return string.IsNullOrWhiteSpace(text) ? "Endpoint reachable & authenticated" : text;
        }
        catch (InvalidOperationException ex) when (ex.Message.Contains("empty transcript"))
        {
            return "Endpoint reachable & authenticated";
        }
    }

    private async Task<string> TranscribeCloudAsync(
        byte[] wavData,
        string baseUrl,
        string apiKey,
        string model,
        string languageCode,
        CancellationToken ct)
    {
        var endpoint = ValidateEndpoint(baseUrl, "/audio/transcriptions");
        if (string.IsNullOrWhiteSpace(apiKey)) throw new InvalidOperationException("ASR API Key is empty.");
        if (string.IsNullOrWhiteSpace(model)) throw new InvalidOperationException("ASR Model is empty.");

        using var form = new MultipartFormDataContent();
        form.Add(new StringContent(model.Trim()), "model");
        form.Add(new StringContent("json"), "response_format");
        if (!string.IsNullOrWhiteSpace(languageCode) && languageCode != "auto")
        {
            form.Add(new StringContent(languageCode), "language");
        }

        var fileContent = new ByteArrayContent(wavData);
        fileContent.Headers.ContentType = new MediaTypeHeaderValue("audio/wav");
        form.Add(fileContent, "file", "audio.wav");

        using var req = new HttpRequestMessage(HttpMethod.Post, endpoint) { Content = form };
        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey.Trim());

        using var resp = await _http.SendAsync(req, ct);
        var body = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"ASR HTTP {(int)resp.StatusCode}: {body[..Math.Min(body.Length, 160)]}");

        using var doc = JsonDocument.Parse(body);
        var text = doc.RootElement.TryGetProperty("text", out var t) ? t.GetString()?.Trim() ?? "" : "";
        if (string.IsNullOrEmpty(text)) throw new InvalidOperationException("ASR returned empty transcript.");
        return text;
    }

    private static async Task<string> TranscribeLocalWhisperAsync(byte[] wavData, AppSettings settings, CancellationToken ct)
    {
        var cli = FindWhisperCli() ?? throw new InvalidOperationException("whisper-cli.exe not found next to VoiceInput.exe or in %AppData%\\VoiceInput.");
        if (!IsLocalModelInstalled()) throw new InvalidOperationException("Local Whisper model is not downloaded yet.");

        var tempWav = Path.Combine(Path.GetTempPath(), $"voiceinput-{Guid.NewGuid():N}.wav");
        try
        {
            await File.WriteAllBytesAsync(tempWav, wavData, ct);
            var lang = string.IsNullOrWhiteSpace(settings.LanguageCode) ? "auto" : settings.LanguageCode;

            var psi = new ProcessStartInfo
            {
                FileName = cli,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
                StandardOutputEncoding = Encoding.UTF8
            };
            psi.ArgumentList.Add("-m"); psi.ArgumentList.Add(LocalModelPath);
            psi.ArgumentList.Add("-f"); psi.ArgumentList.Add(tempWav);
            psi.ArgumentList.Add("-l"); psi.ArgumentList.Add(lang);
            psi.ArgumentList.Add("-t"); psi.ArgumentList.Add(Math.Clamp(Environment.ProcessorCount / 2, 2, 4).ToString());
            psi.ArgumentList.Add("--flash-attn");
            // Dynamic audio-ctx: 512 (~10s) gives ~3-6x faster encoder on short dictations!
            int audioCtx = wavData.Length <= (44 + AudioCaptureService.TargetSampleRate * 2 * 9.5) ? 512 : 0;
            psi.ArgumentList.Add("-ac"); psi.ArgumentList.Add(audioCtx.ToString());
            psi.ArgumentList.Add("-bo"); psi.ArgumentList.Add("1");
            psi.ArgumentList.Add("-bs"); psi.ArgumentList.Add("1");
            psi.ArgumentList.Add("-nf");
            psi.ArgumentList.Add("-mc"); psi.ArgumentList.Add("0");
            psi.ArgumentList.Add("-sns");
            psi.ArgumentList.Add("--no-timestamps");
            psi.ArgumentList.Add("-nt");
            psi.ArgumentList.Add("-np");
            if (lang == "zh")
            {
                var vocab = string.Join("、", settings.CustomVocabularyTerms);
                var prompt = string.IsNullOrEmpty(vocab)
                    ? "以下是普通话语音输入，请输出简体中文并保留标点符号。"
                    : $"以下是普通话语音输入，常用词：{vocab}。";
                psi.ArgumentList.Add("--prompt");
                psi.ArgumentList.Add(prompt);
            }

            using var proc = Process.Start(psi) ?? throw new InvalidOperationException("Failed to start whisper-cli.exe.");
            var output = await proc.StandardOutput.ReadToEndAsync(ct);
            await proc.WaitForExitAsync(ct);

            var cleaned = output.Replace("[BLANK_AUDIO]", "").Replace("(blank audio)", "").Trim();
            if (proc.ExitCode != 0)
            {
                var err = await proc.StandardError.ReadToEndAsync(ct);
                throw new InvalidOperationException($"Local Whisper failed: {err[..Math.Min(err.Length, 160)]}");
            }
            return cleaned;
        }
        finally
        {
            try { if (File.Exists(tempWav)) File.Delete(tempWav); } catch { }
        }
    }

    public static Uri ValidateEndpoint(string baseUrl, string suffix)
    {
        var trimmed = baseUrl.Trim().TrimEnd('/');
        var full = trimmed.EndsWith(suffix, StringComparison.OrdinalIgnoreCase) ? trimmed : trimmed + suffix;
        if (!Uri.TryCreate(full, UriKind.Absolute, out var uri))
            throw new InvalidOperationException("Invalid API Base URL.");
        bool isLocal = uri.Host.Equals("localhost", StringComparison.OrdinalIgnoreCase) || uri.Host == "127.0.0.1";
        if (uri.Scheme != Uri.UriSchemeHttps && !(uri.Scheme == Uri.UriSchemeHttp && isLocal))
            throw new InvalidOperationException("Remote API URL must use HTTPS (HTTP is only allowed for localhost).");
        return uri;
    }
}

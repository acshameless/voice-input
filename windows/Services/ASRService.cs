using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using VoiceInput.Models;

namespace VoiceInput.Services;

/// <summary>
/// Unified Windows ASR engine supporting Top 3 benchmark models:
/// #1 Qwen3-ASR (Alibaba DashScope), #2 Local Whisper Large v3 Turbo (whisper-server.exe / whisper-cli.exe),
/// and #3 Ultra-Fast Cloud (SiliconFlow SenseVoiceSmall / Groq / OpenAI / Custom).
/// </summary>
public sealed class ASRService : IDisposable
{
    public const string LocalModelFilename = "ggml-large-v3-turbo-q5_0.bin";
    private readonly HttpClient _http = new(new SocketsHttpHandler
    {
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        AutomaticDecompression = DecompressionMethods.All,
        AllowAutoRedirect = false
    }) { Timeout = TimeSpan.FromSeconds(25) };
    private readonly object _serverLock = new();
    private Process? _serverProcess;
    private int _serverPort = 18181;
    private System.Threading.Timer? _idleSleepTimer;

    public static string LocalModelPath => Path.Combine(AppSettings.ModelsDir, LocalModelFilename);

    public static string? FindWhisperServer()
    {
        var baseDir = AppContext.BaseDirectory;
        foreach (var path in new[] { Path.Combine(baseDir, "whisper-server.exe"), Path.Combine(AppSettings.AppDataDir, "whisper-server.exe") })
        {
            if (File.Exists(path)) return path;
        }
        return null;
    }

    public void ShutdownLocalServer()
    {
        lock (_serverLock)
        {
            _idleSleepTimer?.Dispose();
            _idleSleepTimer = null;
            if (_serverProcess != null && !_serverProcess.HasExited)
            {
                try { _serverProcess.Kill(entireProcessTree: true); } catch { }
            }
            _serverProcess?.Dispose();
            _serverProcess = null;
        }
    }

    public void Dispose()
    {
        ShutdownLocalServer();
        _http.Dispose();
    }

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
        if (string.IsNullOrWhiteSpace(apiKey)) throw new InvalidOperationException("ASR API Key is empty.");
        if (string.IsNullOrWhiteSpace(model)) throw new InvalidOperationException("ASR Model is empty.");

        // Alibaba DashScope Qwen3-ASR uses OpenAI-compatible /chat/completions with input_audio Base64
        if (baseUrl.Contains("dashscope.aliyuncs.com", StringComparison.OrdinalIgnoreCase) &&
            model.Trim().StartsWith("qwen", StringComparison.OrdinalIgnoreCase))
        {
            var chatEndpoint = ValidateEndpoint(baseUrl, "/chat/completions");
            var audioDataUri = "data:audio/wav;base64," + Convert.ToBase64String(wavData);
            var payload = new
            {
                model = model.Trim(),
                messages = new[]
                {
                    new
                    {
                        role = "user",
                        content = new object[]
                        {
                            new
                            {
                                type = "input_audio",
                                input_audio = new { data = audioDataUri, format = "wav" }
                            }
                        }
                    }
                }
            };
            using var chatReq = new HttpRequestMessage(HttpMethod.Post, chatEndpoint)
            {
                Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json")
            };
            chatReq.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey.Trim());
            using var chatResp = await _http.SendAsync(chatReq, ct);
            var chatBody = await chatResp.Content.ReadAsStringAsync(ct);
            if (!chatResp.IsSuccessStatusCode)
                throw new InvalidOperationException($"ASR HTTP {(int)chatResp.StatusCode}: {chatBody[..Math.Min(chatBody.Length, 160)]}");
            using var chatDoc = JsonDocument.Parse(chatBody);
            var chatText = chatDoc.RootElement.GetProperty("choices")[0].GetProperty("message").GetProperty("content").GetString()?.Trim() ?? "";
            if (string.IsNullOrEmpty(chatText)) throw new InvalidOperationException("ASR returned empty transcript.");
            return chatText;
        }

        var endpoint = ValidateEndpoint(baseUrl, "/audio/transcriptions");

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

    private async Task<string> TranscribeLocalWhisperAsync(byte[] wavData, AppSettings settings, CancellationToken ct)
    {
        if (!IsLocalModelInstalled()) throw new InvalidOperationException("Local Whisper model is not downloaded yet.");
        var lang = string.IsNullOrWhiteSpace(settings.LanguageCode) ? "auto" : settings.LanguageCode;

        // Fast path: resident whisper-server.exe on 127.0.0.1 (avoids 547 MB cold reload per dictation, auto-sleeps after 5m idle)
        if (EnsureWindowsServerRunning())
        {
            try
            {
                return await TranscribeViaResidentServerAsync(wavData, lang, settings.CustomVocabularyTerms, ct);
            }
            catch { /* Fall through to whisper-cli.exe if server is still warming */ }
        }

        var cli = FindWhisperCli() ?? throw new InvalidOperationException("whisper-cli.exe / whisper-server.exe not found next to VoiceInput.exe or in %AppData%\\VoiceInput.");

        var tempWav = Path.Combine(Path.GetTempPath(), $"voiceinput-{Guid.NewGuid():N}.wav");
        try
        {
            await File.WriteAllBytesAsync(tempWav, wavData, ct);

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
            psi.ArgumentList.Add("-bo"); psi.ArgumentList.Add("1");
            psi.ArgumentList.Add("-bs"); psi.ArgumentList.Add("1");
            psi.ArgumentList.Add("-nf");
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
            // Drain stdout and stderr concurrently BEFORE WaitForExitAsync to prevent OS pipe deadlock
            var outTask = proc.StandardOutput.ReadToEndAsync(ct);
            var errTask = proc.StandardError.ReadToEndAsync(ct);
            await Task.WhenAll(outTask, errTask);
            await proc.WaitForExitAsync(ct);

            var cleaned = outTask.Result.Replace("[BLANK_AUDIO]", "").Replace("(blank audio)", "").Trim();
            if (proc.ExitCode != 0)
            {
                var err = errTask.Result;
                throw new InvalidOperationException($"Local Whisper failed: {err[..Math.Min(err.Length, 160)]}");
            }
            return cleaned;
        }
        finally
        {
            try { if (File.Exists(tempWav)) File.Delete(tempWav); } catch { }
        }
    }

    private bool EnsureWindowsServerRunning()
    {
        var serverBin = FindWhisperServer();
        if (serverBin == null) return false;
        lock (_serverLock)
        {
            _idleSleepTimer?.Dispose();
            _idleSleepTimer = new System.Threading.Timer(_ => ShutdownLocalServer(), null, TimeSpan.FromMinutes(5), Timeout.InfiniteTimeSpan);
            if (_serverProcess != null && !_serverProcess.HasExited) return true;

            _serverPort = Random.Shared.Next(18100, 18900);
            var psi = new ProcessStartInfo
            {
                FileName = serverBin,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            psi.ArgumentList.Add("-m"); psi.ArgumentList.Add(LocalModelPath);
            psi.ArgumentList.Add("-l"); psi.ArgumentList.Add("auto");
            psi.ArgumentList.Add("--host"); psi.ArgumentList.Add("127.0.0.1");
            psi.ArgumentList.Add("--port"); psi.ArgumentList.Add(_serverPort.ToString());
            psi.ArgumentList.Add("-t"); psi.ArgumentList.Add(Math.Clamp(Environment.ProcessorCount / 2, 2, 4).ToString());
            psi.ArgumentList.Add("--flash-attn");
            psi.ArgumentList.Add("-bo"); psi.ArgumentList.Add("1");
            psi.ArgumentList.Add("-bs"); psi.ArgumentList.Add("1");
            psi.ArgumentList.Add("-nf");
            psi.ArgumentList.Add("-nt");
            psi.ArgumentList.Add("-sns");
            _serverProcess = Process.Start(psi);
            return _serverProcess != null;
        }
    }

    private async Task<string> TranscribeViaResidentServerAsync(byte[] wavData, string lang, string[] customTerms, CancellationToken ct)
    {
        int port;
        lock (_serverLock) { port = _serverPort; }
        using var form = new MultipartFormDataContent();
        form.Add(new StringContent("json"), "response_format");
        form.Add(new StringContent("0.0"), "temperature");
        form.Add(new StringContent("0.0"), "temperature_inc");
        form.Add(new StringContent("false"), "translate");
        form.Add(new StringContent(lang), "language");
        if (lang == "zh")
        {
            var vocab = string.Join("、", customTerms);
            var prompt = string.IsNullOrEmpty(vocab) ? "以下是普通话语音输入，请输出简体中文并保留标点符号。" : $"以下是普通话语音输入，常用词：{vocab}。";
            form.Add(new StringContent(prompt), "prompt");
        }
        var fileContent = new ByteArrayContent(wavData);
        fileContent.Headers.ContentType = new MediaTypeHeaderValue("audio/wav");
        form.Add(fileContent, "file", "audio.wav");

        using var resp = await _http.PostAsync($"http://127.0.0.1:{port}/inference", form, ct);
        resp.EnsureSuccessStatusCode();
        var body = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(body);
        var text = doc.RootElement.TryGetProperty("text", out var t) ? t.GetString() ?? "" : "";
        return text.Replace("[BLANK_AUDIO]", "").Replace("(blank audio)", "").Trim();
    }

    public static Uri ValidateEndpoint(string baseUrl, string suffix)
    {
        var trimmed = baseUrl.Trim().TrimEnd('/');
        var full = trimmed.EndsWith(suffix, StringComparison.OrdinalIgnoreCase) ? trimmed : trimmed + suffix;
        if (!Uri.TryCreate(full, UriKind.Absolute, out var uri))
            throw new InvalidOperationException("Invalid API Base URL.");
        bool isLocalOrLan = uri.Host.Equals("localhost", StringComparison.OrdinalIgnoreCase)
            || uri.Host == "127.0.0.1"
            || uri.Host.EndsWith(".local", StringComparison.OrdinalIgnoreCase)
            || uri.Host.StartsWith("192.168.", StringComparison.Ordinal)
            || uri.Host.StartsWith("10.", StringComparison.Ordinal);
        if (uri.Scheme != Uri.UriSchemeHttps && !(uri.Scheme == Uri.UriSchemeHttp && isLocalOrLan))
            throw new InvalidOperationException("Remote API URL must use HTTPS (HTTP is only allowed for localhost).");
        return uri;
    }
}

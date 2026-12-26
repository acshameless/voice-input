using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using VoiceInput.Models;

namespace VoiceInput.Services;

/// <summary>
/// Conservative OpenAI-compatible LLM text refiner with strict output guards.
/// </summary>
public sealed class LLMRefiner
{
    private const string SystemPrompt = """
        You are a conservative speech-to-text post-processor.
        ONLY fix obvious ASR errors (Chinese homophone typos, English technical terms misheard as Chinese such as 配森→Python, 杰森→JSON, 极特→Git, and mixed ZH/EN/JA/KO phonetic transliterations such as 空尼奇瓦→こんにちは, 阿尼哈塞哟→안녕하세요).
        NEVER rewrite, summarize, translate, or add commentary. If the text looks correct, return it verbatim.
        """;

    private readonly HttpClient _http = new(new SocketsHttpHandler
    {
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        AutomaticDecompression = DecompressionMethods.All,
        AllowAutoRedirect = false
    }) { Timeout = TimeSpan.FromSeconds(15) };

    public async Task<string> RefineAsync(string text, AppSettings settings, CancellationToken ct = default)
    {
        var trimmed = text.Trim();
        if (string.IsNullOrEmpty(trimmed)) return text;

        var terms = settings.SendVoiceProfileToLlm ? settings.CustomVocabularyTerms : Array.Empty<string>();
        var refined = await SendAsync(trimmed, settings.LlmBaseUrl, settings.GetLlmApiKey(), settings.LlmModel, terms, ct);
        return IsConservative(trimmed, refined) ? refined : trimmed;
    }

    public Task<string> TestConnectionAsync(string baseUrl, string apiKey, string model, CancellationToken ct = default) =>
        SendAsync("测试配森和杰森", baseUrl, apiKey, model, Array.Empty<string>(), ct);

    private async Task<string> SendAsync(string userText, string baseUrl, string apiKey, string model, string[] customTerms, CancellationToken ct)
    {
        var endpoint = ASRService.ValidateEndpoint(baseUrl, "/chat/completions");
        if (string.IsNullOrWhiteSpace(apiKey)) throw new InvalidOperationException("LLM API Key is empty.");
        if (string.IsNullOrWhiteSpace(model)) throw new InvalidOperationException("LLM Model is empty.");

        var prompt = customTerms.Length == 0
            ? SystemPrompt
            : SystemPrompt + "\nPreferred custom vocabulary: " + string.Join(", ", customTerms);

        var payload = new
        {
            model = model.Trim(),
            temperature = 0.0,
            messages = new[]
            {
                new { role = "system", content = prompt },
                new { role = "user", content = userText }
            }
        };

        using var req = new HttpRequestMessage(HttpMethod.Post, endpoint)
        {
            Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json")
        };
        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey.Trim());

        using var resp = await _http.SendAsync(req, ct);
        var body = await resp.Content.ReadAsStringAsync(ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"LLM HTTP {(int)resp.StatusCode}: {body[..Math.Min(body.Length, 160)]}");

        using var doc = JsonDocument.Parse(body);
        var choice = doc.RootElement.GetProperty("choices")[0];
        if (choice.TryGetProperty("finish_reason", out var fr))
        {
            var reason = fr.GetString()?.ToLowerInvariant();
            if (reason == "length" || reason == "content_filter")
                throw new InvalidOperationException($"LLM response was incomplete ({reason}).");
        }

        return choice.GetProperty("message").GetProperty("content").GetString()?.Trim() ?? userText;
    }

    private static readonly string[] ForbiddenPrefixes =
    {
        "here is the corrected", "corrected text:", "sure,",
        "修正后的文本", "修改后的文本", "以下是修正"
    };

    private static bool IsConservative(string original, string refined)
    {
        if (string.IsNullOrWhiteSpace(refined) || refined.Contains("```")) return false;
        var lower = refined.ToLowerInvariant();
        foreach (var prefix in ForbiddenPrefixes)
        {
            if (lower.StartsWith(prefix, StringComparison.Ordinal)) return false;
        }
        if (original.Length >= 10)
        {
            double ratio = (double)refined.Length / original.Length;
            if (ratio < 0.45 || ratio > 2.6) return false;
        }
        return true;
    }
}

using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace VoiceInput.Models;

public enum ASREngine
{
    Qwen3Cloud,
    LocalWhisper,
    FastCloud
}

public enum ModelDownloadSource
{
    ModelScope,
    HFMirror,
    HuggingFace
}

public enum PushToTalkKey
{
    RightAlt,
    RightCtrl,
    LeftCtrl,
    F13
}

public record DictationRecord(
    Guid Id,
    DateTime Timestamp,
    string Text,
    string EngineLabel,
    string LanguageLabel,
    int LatencyMs
);

public sealed class AppSettings
{
    public static AppSettings Shared { get; } = Load();

    public static readonly string AppDataDir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "VoiceInput"
    );
    public static readonly string ModelsDir = Path.Combine(AppDataDir, "Models");
    private static readonly string SettingsPath = Path.Combine(AppDataDir, "settings.json");

    public ASREngine Engine { get; set; } = ASREngine.Qwen3Cloud;
    public string LanguageCode { get; set; } = "auto"; // auto, zh, en, ja, ko, fr
    public PushToTalkKey Hotkey { get; set; } = PushToTalkKey.RightAlt;
    public ModelDownloadSource DownloadSource { get; set; } = ModelDownloadSource.ModelScope;

    // Cloud ASR (Qwen3 / SiliconFlow / Groq / OpenAI / Custom)
    public string AsrBaseUrl { get; set; } = "https://dashscope.aliyuncs.com/compatible-mode/v1";
    public string AsrModel { get; set; } = "qwen3-asr-flash";
    public string EncryptedAsrApiKey { get; set; } = "";

    // LLM Refinement
    public bool LlmEnabled { get; set; } = false;
    public string LlmBaseUrl { get; set; } = "https://api.deepseek.com/v1";
    public string LlmModel { get; set; } = "deepseek-flash";
    public string EncryptedLlmApiKey { get; set; } = "";

    // Vocabulary & UX
    public string CustomVocabulary { get; set; } = "";
    public bool SoundFeedbackEnabled { get; set; } = true;
    public bool AutoPressEnter { get; set; } = true;
    public bool SendVoiceProfileToLlm { get; set; } = false;

    public List<DictationRecord> History { get; set; } = new();

    private readonly object _saveLock = new();

    public event Action? SettingsChanged;

    public string GetAsrApiKey() => UnprotectSecret(EncryptedAsrApiKey);
    public void SetAsrApiKey(string plain) => EncryptedAsrApiKey = ProtectSecret(plain);

    public string GetLlmApiKey() => UnprotectSecret(EncryptedLlmApiKey);
    public void SetLlmApiKey(string plain) => EncryptedLlmApiKey = ProtectSecret(plain);

    public string[] CustomVocabularyTerms => CustomVocabulary
        .Split(new[] { ',', '，', '\n', '\r', ';', '；' }, StringSplitOptions.RemoveEmptyEntries)
        .Select(t => t.Trim())
        .Where(t => t.Length > 0)
        .ToArray();

    public void AddHistory(string text, string engineLabel, string langLabel, int latencyMs)
    {
        var trimmed = text.Trim();
        if (string.IsNullOrEmpty(trimmed)) return;
        lock (_saveLock)
        {
            History.Insert(0, new DictationRecord(Guid.NewGuid(), DateTime.Now, trimmed, engineLabel, langLabel, latencyMs));
            if (History.Count > 50) History = History.Take(50).ToList();
            SaveLocked();
        }
        SettingsChanged?.Invoke();
    }

    public void Save()
    {
        lock (_saveLock)
        {
            SaveLocked();
        }
        SettingsChanged?.Invoke();
    }

    private void SaveLocked()
    {
        Directory.CreateDirectory(AppDataDir);
        var json = JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true });
        var tempPath = SettingsPath + ".tmp";
        File.WriteAllText(tempPath, json, Encoding.UTF8);
        File.Move(tempPath, SettingsPath, overwrite: true);
    }

    private static AppSettings Load()
    {
        try
        {
            Directory.CreateDirectory(AppDataDir);
            Directory.CreateDirectory(ModelsDir);
            if (File.Exists(SettingsPath))
            {
                var json = File.ReadAllText(SettingsPath, Encoding.UTF8);
                return JsonSerializer.Deserialize<AppSettings>(json) ?? new AppSettings();
            }
        }
        catch { }
        return new AppSettings();
    }

    private static string ProtectSecret(string plain)
    {
        var trimmed = plain.Trim();
        if (string.IsNullOrEmpty(trimmed)) return "";
        try
        {
            var bytes = Encoding.UTF8.GetBytes(trimmed);
            var protectedBytes = ProtectedData.Protect(bytes, null, DataProtectionScope.CurrentUser);
            return Convert.ToBase64String(protectedBytes);
        }
        catch
        {
            return "";
        }
    }

    private static string UnprotectSecret(string cipherBase64)
    {
        if (string.IsNullOrEmpty(cipherBase64)) return "";
        try
        {
            var bytes = Convert.FromBase64String(cipherBase64);
            var plainBytes = ProtectedData.Unprotect(bytes, null, DataProtectionScope.CurrentUser);
            return Encoding.UTF8.GetString(plainBytes);
        }
        catch
        {
            return "";
        }
    }
}

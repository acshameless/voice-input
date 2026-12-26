using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using VoiceInput.Models;
using VoiceInput.Services;
using Brush = System.Windows.Media.Brush;
using Button = System.Windows.Controls.Button;
using Color = System.Windows.Media.Color;
using ComboBox = System.Windows.Controls.ComboBox;

namespace VoiceInput.UI;

public partial class SettingsWindow : Window
{
    private readonly AppSettings _settings;
    private readonly ASRService _asrService;
    private readonly LLMRefiner _llmRefiner;
    private CancellationTokenSource? _downloadCts;

    public SettingsWindow(AppSettings settings, ASRService asrService, LLMRefiner llmRefiner)
    {
        InitializeComponent();
        _settings = settings;
        _asrService = asrService;
        _llmRefiner = llmRefiner;
        LoadValues();
    }

    public void RefreshHistory()
    {
        HistoryList.Items.Clear();
        foreach (var rec in _settings.History)
        {
            HistoryList.Items.Add($"[{rec.Timestamp:HH:mm:ss} · {rec.EngineLabel} · {rec.LatencyMs}ms]  {rec.Text}");
        }
    }

    private void LoadValues()
    {
        SelectComboByTag(LanguageCombo, _settings.LanguageCode);
        SelectComboByTag(MirrorCombo, _settings.DownloadSource.ToString());
        SelectComboByTag(HotkeyCombo, _settings.Hotkey.ToString());

        if (_settings.AsrBaseUrl.Contains("dashscope", StringComparison.OrdinalIgnoreCase))
        {
            QwenKeyBox.Password = _settings.GetAsrApiKey();
        }
        else
        {
            FastCloudUrlBox.Text = _settings.AsrBaseUrl;
            FastCloudModelBox.Text = _settings.AsrModel;
            FastCloudKeyBox.Password = _settings.GetAsrApiKey();
        }

        LlmEnabledCheck.IsChecked = _settings.LlmEnabled;
        LlmUrlBox.Text = _settings.LlmBaseUrl;
        LlmModelBox.Text = _settings.LlmModel;
        LlmKeyBox.Password = _settings.GetLlmApiKey();

        VocabularyBox.Text = _settings.CustomVocabulary;
        AutoEnterCheck.IsChecked = _settings.AutoPressEnter;
        SoundCheck.IsChecked = _settings.SoundFeedbackEnabled;
        SidebarStatusText.Text = $"Hold {_settings.Hotkey} • {_settings.Engine}";

        RefreshLocalStatus();
        RefreshHistory();
    }

    private void RefreshLocalStatus()
    {
        bool installed = ASRService.IsLocalModelInstalled();
        bool hasCli = ASRService.FindWhisperCli() != null;
        LocalModelStatusText.Text = installed
            ? (hasCli ? "✓ Ready (547 MB + whisper-cli.exe)" : "Model downloaded (place whisper-cli.exe next to app)")
            : "Not downloaded (547 MB)";
        DownloadLocalBtn.Content = installed ? "Re-download" : "Download (547 MB)";
    }

    private void SwitchTab(UIElement activePanel, Button activeNav)
    {
        SpeechPanel.Visibility = Visibility.Collapsed;
        LlmPanel.Visibility = Visibility.Collapsed;
        HistoryPanel.Visibility = Visibility.Collapsed;
        GeneralPanel.Visibility = Visibility.Collapsed;
        activePanel.Visibility = Visibility.Visible;

        var emerald = new SolidColorBrush(Color.FromRgb(13, 53, 46));
        var gold = new SolidColorBrush(Color.FromRgb(231, 201, 131));
        var ivory = new SolidColorBrush(Color.FromRgb(248, 243, 232));

        foreach (var btn in new[] { NavSpeechBtn, NavLlmBtn, NavHistoryBtn, NavGeneralBtn })
        {
            btn.Background = btn == activeNav ? gold : System.Windows.Media.Brushes.Transparent;
            btn.Foreground = btn == activeNav ? emerald : ivory;
            btn.FontWeight = btn == activeNav ? FontWeights.SemiBold : FontWeights.Normal;
        }
    }

    private void NavSpeech_Click(object sender, RoutedEventArgs e) => SwitchTab(SpeechPanel, NavSpeechBtn);
    private void NavLlm_Click(object sender, RoutedEventArgs e) => SwitchTab(LlmPanel, NavLlmBtn);
    private void NavHistory_Click(object sender, RoutedEventArgs e) { RefreshHistory(); SwitchTab(HistoryPanel, NavHistoryBtn); }
    private void NavGeneral_Click(object sender, RoutedEventArgs e) => SwitchTab(GeneralPanel, NavGeneralBtn);

    private void LanguageCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (LanguageCombo.SelectedItem is ComboBoxItem item && item.Tag is string code)
        {
            _settings.LanguageCode = code;
            _settings.Save();
        }
    }

    private void FastCloudPreset_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (FastCloudUrlBox == null || FastCloudModelBox == null) return;
        if (FastCloudPresetCombo.SelectedItem is ComboBoxItem item && item.Tag is string tag)
        {
            switch (tag)
            {
                case "siliconflow":
                    FastCloudUrlBox.Text = "https://api.siliconflow.cn/v1";
                    FastCloudModelBox.Text = "FunAudioLLM/SenseVoiceSmall";
                    break;
                case "groq":
                    FastCloudUrlBox.Text = "https://api.groq.com/openai/v1";
                    FastCloudModelBox.Text = "whisper-large-v3-turbo";
                    break;
                case "openai":
                    FastCloudUrlBox.Text = "https://api.openai.com/v1";
                    FastCloudModelBox.Text = "gpt-4o-transcribe";
                    break;
            }
        }
    }

    private async void TestQwen_Click(object sender, RoutedEventArgs e)
    {
        SetBanner(AsrStatusBanner, "Testing Qwen3-ASR…", false);
        try
        {
            var res = await _asrService.TestCloudConnectionAsync("https://dashscope.aliyuncs.com/compatible-mode/v1", QwenKeyBox.Password, "qwen3-asr-flash");
            SetBanner(AsrStatusBanner, $"Connected: {res}", false);
        }
        catch (Exception ex) { SetBanner(AsrStatusBanner, ex.Message, true); }
    }

    private void SaveQwen_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrWhiteSpace(QwenKeyBox.Password)) { SetBanner(AsrStatusBanner, "Please enter your DashScope API Key.", true); return; }
        _settings.Engine = ASREngine.Qwen3Cloud;
        _settings.AsrBaseUrl = "https://dashscope.aliyuncs.com/compatible-mode/v1";
        _settings.AsrModel = "qwen3-asr-flash";
        _settings.SetAsrApiKey(QwenKeyBox.Password);
        _settings.Save();
        SetBanner(AsrStatusBanner, "Qwen3-ASR (#1 Benchmark) is now active!", false);
    }

    private async void DownloadLocal_Click(object sender, RoutedEventArgs e)
    {
        if (_downloadCts != null)
        {
            _downloadCts.Cancel();
            return;
        }

        var sourceTag = (MirrorCombo.SelectedItem as ComboBoxItem)?.Tag as string ?? "ModelScope";
        var source = Enum.TryParse<ModelDownloadSource>(sourceTag, out var parsed) ? parsed : ModelDownloadSource.ModelScope;
        _settings.DownloadSource = source;
        _settings.Save();

        _downloadCts = new CancellationTokenSource();
        LocalDownloadBar.Visibility = Visibility.Visible;
        DownloadLocalBtn.Content = "Cancel";
        try
        {
            var progress = new Progress<(double p, double rec, double tot)>(val =>
            {
                LocalDownloadBar.Value = val.p * 100.0;
                LocalModelStatusText.Text = $"Downloading… {val.p * 100:0}% ({val.rec:0.0} / {val.tot:0.0} MB)";
            });
            await _asrService.DownloadLocalModelAsync(source, progress, _downloadCts.Token);
            SetBanner(AsrStatusBanner, "Downloaded Whisper Large v3 Turbo Q5!", false);
        }
        catch (OperationCanceledException)
        {
            SetBanner(AsrStatusBanner, "Download cancelled.", false);
        }
        catch (Exception ex)
        {
            SetBanner(AsrStatusBanner, $"Download failed: {ex.Message}", true);
        }
        finally
        {
            _downloadCts?.Dispose();
            _downloadCts = null;
            LocalDownloadBar.Visibility = Visibility.Collapsed;
            RefreshLocalStatus();
        }
    }

    private void ActivateLocal_Click(object sender, RoutedEventArgs e)
    {
        if (!ASRService.IsLocalModelInstalled()) { SetBanner(AsrStatusBanner, "Download Whisper Large v3 Turbo first.", true); return; }
        _settings.Engine = ASREngine.LocalWhisper;
        _settings.Save();
        SetBanner(AsrStatusBanner, "Local Offline Whisper is now active!", false);
    }

    private async void TestFastCloud_Click(object sender, RoutedEventArgs e)
    {
        SetBanner(AsrStatusBanner, "Testing Cloud ASR…", false);
        try
        {
            var res = await _asrService.TestCloudConnectionAsync(FastCloudUrlBox.Text, FastCloudKeyBox.Password, FastCloudModelBox.Text);
            SetBanner(AsrStatusBanner, $"Connected: {res}", false);
        }
        catch (Exception ex) { SetBanner(AsrStatusBanner, ex.Message, true); }
    }

    private void SaveFastCloud_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrWhiteSpace(FastCloudKeyBox.Password)) { SetBanner(AsrStatusBanner, "Please enter an API Key.", true); return; }
        _settings.Engine = ASREngine.FastCloud;
        _settings.AsrBaseUrl = FastCloudUrlBox.Text.Trim();
        _settings.AsrModel = FastCloudModelBox.Text.Trim();
        _settings.SetAsrApiKey(FastCloudKeyBox.Password);
        _settings.Save();
        SetBanner(AsrStatusBanner, $"Cloud ASR ({_settings.AsrModel}) is now active!", false);
    }

    private async void TestLlm_Click(object sender, RoutedEventArgs e)
    {
        SetBanner(LlmStatusBanner, "Testing LLM connection…", false);
        try
        {
            var sample = await _llmRefiner.TestConnectionAsync(LlmUrlBox.Text, LlmKeyBox.Password, LlmModelBox.Text);
            SetBanner(LlmStatusBanner, $"Connected! Sample: {sample}", false);
        }
        catch (Exception ex) { SetBanner(LlmStatusBanner, ex.Message, true); }
    }

    private void SaveLlm_Click(object sender, RoutedEventArgs e)
    {
        _settings.LlmEnabled = LlmEnabledCheck.IsChecked == true;
        _settings.LlmBaseUrl = LlmUrlBox.Text.Trim();
        _settings.LlmModel = LlmModelBox.Text.Trim();
        _settings.SetLlmApiKey(LlmKeyBox.Password);
        _settings.Save();
        SetBanner(LlmStatusBanner, "LLM settings saved (API Key encrypted with Windows DPAPI).", false);
    }

    private void ClearHistory_Click(object sender, RoutedEventArgs e)
    {
        _settings.History.Clear();
        _settings.Save();
        RefreshHistory();
    }

    private void HistoryList_DoubleClick(object sender, MouseButtonEventArgs e)
    {
        int idx = HistoryList.SelectedIndex;
        if (idx >= 0 && idx < _settings.History.Count)
        {
            System.Windows.Clipboard.SetText(_settings.History[idx].Text);
        }
    }

    private void SaveGeneral_Click(object sender, RoutedEventArgs e)
    {
        if (HotkeyCombo.SelectedItem is ComboBoxItem item && item.Tag is string tag && Enum.TryParse<PushToTalkKey>(tag, out var key))
        {
            _settings.Hotkey = key;
        }
        _settings.CustomVocabulary = VocabularyBox.Text;
        _settings.AutoPressEnter = AutoEnterCheck.IsChecked == true;
        _settings.SoundFeedbackEnabled = SoundCheck.IsChecked == true;
        _settings.Save();
        SidebarStatusText.Text = $"Hold {_settings.Hotkey} • {_settings.Engine}";
        SetBanner(GeneralStatusBanner, "General settings saved.", false);
    }

    private static void SetBanner(TextBlock tb, string msg, bool isError)
    {
        tb.Text = msg;
        tb.Foreground = new SolidColorBrush(isError ? Color.FromRgb(200, 50, 50) : Color.FromRgb(47, 168, 102));
    }

    private static void SelectComboByTag(ComboBox combo, string tag)
    {
        foreach (ComboBoxItem item in combo.Items)
        {
            if (string.Equals(item.Tag as string, tag, StringComparison.OrdinalIgnoreCase))
            {
                combo.SelectedItem = item;
                return;
            }
        }
        if (combo.Items.Count > 0) combo.SelectedIndex = 0;
    }
}

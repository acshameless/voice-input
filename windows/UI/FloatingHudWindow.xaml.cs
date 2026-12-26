using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Border = System.Windows.Controls.Border;
using Brush = System.Windows.Media.Brush;
using Color = System.Windows.Media.Color;

namespace VoiceInput.UI;

public partial class FloatingHudWindow : Window
{
    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_NOACTIVATE = 0x08000000;
    private const int WS_EX_TOOLWINDOW = 0x00000080;

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr hwnd, int index);

    [DllImport("user32.dll")]
    private static extern int SetWindowLong(IntPtr hwnd, int index, int newStyle);

    private static readonly double[] BarWeights = { 0.5, 0.8, 1.0, 0.75, 0.55 };
    private readonly Border[] _bars;
    private readonly DispatcherTimer _waveTimer;
    private readonly Random _rng = new();

    private double _targetRms;
    private double _smoothed;
    private bool _refiningMode;
    private double _phase;

    public FloatingHudWindow()
    {
        InitializeComponent();
        _bars = new[] { Bar0, Bar1, Bar2, Bar3, Bar4 };
        _waveTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _waveTimer.Tick += (_, _) => TickWave();
        SourceInitialized += (_, _) => ApplyNoActivateStyle();
    }

    private void ApplyNoActivateStyle()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        int exStyle = GetWindowLong(hwnd, GWL_EXSTYLE);
        SetWindowLong(hwnd, GWL_EXSTYLE, exStyle | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW);
    }

    public void ShowRecording(string placeholder = "Listening…")
    {
        Dispatcher.Invoke(() =>
        {
            _refiningMode = false;
            _targetRms = 0;
            _smoothed = 0;
            StatusDot.Fill = new SolidColorBrush(Color.FromRgb(229, 72, 77));
            StatusText.Text = placeholder;
            StatusText.Foreground = new SolidColorBrush(Color.FromRgb(198, 212, 205));
            SetBarColor(Color.FromRgb(231, 201, 131));
            PositionBottomCenter();
            Show();
            _waveTimer.Start();
        });
    }

    public void UpdateAudioLevel(double level)
    {
        _targetRms = Math.Clamp(level, 0.0, 1.0);
    }

    public void ShowProcessing(string message)
    {
        Dispatcher.Invoke(() =>
        {
            _refiningMode = true;
            StatusDot.Fill = new SolidColorBrush(Color.FromRgb(231, 201, 131));
            StatusText.Text = message;
            StatusText.Foreground = new SolidColorBrush(Color.FromRgb(231, 201, 131));
            SetBarColor(Color.FromRgb(198, 154, 75));
            PositionBottomCenter();
        });
    }

    public void ShowTemporaryStatus(string message, bool isSuccess)
    {
        Dispatcher.Invoke(async () =>
        {
            _waveTimer.Stop();
            var color = isSuccess ? Color.FromRgb(47, 168, 102) : Color.FromRgb(229, 130, 60);
            StatusDot.Fill = new SolidColorBrush(color);
            StatusText.Text = message;
            StatusText.Foreground = new SolidColorBrush(color);
            PositionBottomCenter();
            if (!IsVisible) Show();
            await Task.Delay(isSuccess ? 2400 : 2200);
            if (StatusText.Text == message) Hide();
        });
    }

    public void HideHud()
    {
        Dispatcher.Invoke(() =>
        {
            _waveTimer.Stop();
            Hide();
        });
    }

    private void TickWave()
    {
        if (_refiningMode)
        {
            _phase += 0.09;
            for (int i = 0; i < _bars.Length; i++)
            {
                double w = 0.5 + 0.5 * Math.Sin(_phase - i * 0.65);
                _bars[i].Height = 5.0 + w * 10.0;
            }
            return;
        }

        double alpha = _targetRms > _smoothed ? 0.40 : 0.15;
        _smoothed += (_targetRms - _smoothed) * alpha;
        for (int i = 0; i < _bars.Length; i++)
        {
            double jitter = (_rng.NextDouble() * 0.08) - 0.04;
            double level = Math.Clamp(_smoothed * BarWeights[i] + jitter, 0.0, 1.0);
            _bars[i].Height = 5.0 + level * 25.0;
        }
    }

    private void SetBarColor(Color color)
    {
        Brush brush = new SolidColorBrush(color);
        foreach (var bar in _bars) bar.Background = brush;
    }

    private void PositionBottomCenter()
    {
        UpdateLayout();
        var workArea = SystemParameters.WorkArea;
        Left = workArea.Left + (workArea.Width - ActualWidth) / 2.0;
        Top = workArea.Bottom - Height - 56;
    }
}

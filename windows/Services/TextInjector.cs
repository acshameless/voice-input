using System.Runtime.InteropServices;
using System.Windows;

namespace VoiceInput.Services;

/// <summary>
/// Focus-bound clipboard + SendInput Ctrl+V injector with original clipboard restoration.
/// </summary>
public sealed class TextInjector
{
    private const uint INPUT_KEYBOARD = 1;
    private const uint KEYEVENTF_KEYUP = 0x0002;
    private const ushort VK_CONTROL = 0x11;
    private const ushort VK_V = 0x56;

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

    [StructLayout(LayoutKind.Sequential)]
    private struct INPUT
    {
        public uint type;
        public InputUnion U;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public KEYBDINPUT ki;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KEYBDINPUT
    {
        public ushort wVk;
        public ushort wScan;
        public uint dwFlags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    public async Task<bool> InjectAsync(string text, IntPtr expectedTargetWindow)
    {
        if (string.IsNullOrWhiteSpace(text)) return false;
        if (expectedTargetWindow == IntPtr.Zero || GetForegroundWindow() != expectedTargetWindow)
            return false;

        string? previousText = null;
        bool hadText = false;

        await System.Windows.Application.Current.Dispatcher.InvokeAsync(() =>
        {
            if (System.Windows.Clipboard.ContainsText())
            {
                hadText = true;
                previousText = System.Windows.Clipboard.GetText();
            }
            System.Windows.Clipboard.SetText(text);
        });

        await Task.Delay(25);
        if (GetForegroundWindow() != expectedTargetWindow) return false;

        SendCtrlV();

        // Restore original clipboard asynchronously after target app consumes Ctrl+V
        _ = Task.Run(async () =>
        {
            await Task.Delay(200);
            await System.Windows.Application.Current.Dispatcher.InvokeAsync(() =>
            {
                try
                {
                    if (hadText && previousText != null && System.Windows.Clipboard.ContainsText() &&
                        System.Windows.Clipboard.GetText() == text)
                    {
                        System.Windows.Clipboard.SetText(previousText);
                    }
                }
                catch { }
            });
        });

        return true;
    }

    private static void SendCtrlV()
    {
        var inputs = new INPUT[]
        {
            MakeKey(VK_CONTROL, 0),
            MakeKey(VK_V, 0),
            MakeKey(VK_V, KEYEVENTF_KEYUP),
            MakeKey(VK_CONTROL, KEYEVENTF_KEYUP)
        };
        SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<INPUT>());
    }

    private static INPUT MakeKey(ushort vk, uint flags) => new()
    {
        type = INPUT_KEYBOARD,
        U = new InputUnion { ki = new KEYBDINPUT { wVk = vk, dwFlags = flags } }
    };
}

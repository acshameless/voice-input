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
    private const ushort VK_RETURN = 0x0D;

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    public static bool IsOwnProcessWindow(IntPtr hWnd)
    {
        if (hWnd == IntPtr.Zero) return false;
        GetWindowThreadProcessId(hWnd, out uint pid);
        return pid == (uint)Environment.ProcessId;
    }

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

    public async Task<bool> InjectAsync(string text, IntPtr expectedTargetWindow, bool pressEnterAfterPaste = false)
    {
        if (string.IsNullOrWhiteSpace(text)) return false;
        if (expectedTargetWindow == IntPtr.Zero || IsOwnProcessWindow(expectedTargetWindow) || GetForegroundWindow() != expectedTargetWindow)
            return false;

        await System.Windows.Application.Current.Dispatcher.InvokeAsync(() =>
        {
            System.Windows.Clipboard.SetText(text);
        });

        await Task.Delay(25);
        if (GetForegroundWindow() != expectedTargetWindow) return false;

        if (!SendCtrlV()) return false;

        if (pressEnterAfterPaste)
        {
            await Task.Delay(95);
            if (GetForegroundWindow() == expectedTargetWindow)
            {
                _ = SendEnter();
            }
        }

        return true;
    }

    private static bool SendEnter()
    {
        var inputs = new INPUT[]
        {
            MakeKey(VK_RETURN, 0),
            MakeKey(VK_RETURN, KEYEVENTF_KEYUP)
        };
        return SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<INPUT>()) == inputs.Length;
    }

    private static bool SendCtrlV()
    {
        var inputs = new INPUT[]
        {
            MakeKey(VK_CONTROL, 0),
            MakeKey(VK_V, 0),
            MakeKey(VK_V, KEYEVENTF_KEYUP),
            MakeKey(VK_CONTROL, KEYEVENTF_KEYUP)
        };
        return SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<INPUT>()) == inputs.Length;
    }

    private static INPUT MakeKey(ushort vk, uint flags) => new()
    {
        type = INPUT_KEYBOARD,
        U = new InputUnion { ki = new KEYBDINPUT { wVk = vk, dwFlags = flags } }
    };
}

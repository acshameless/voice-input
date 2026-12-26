using System.Diagnostics;
using System.Runtime.InteropServices;
using VoiceInput.Models;

namespace VoiceInput.Services;

/// <summary>
/// Global Win32 WH_KEYBOARD_LL hook for Push-to-Talk dictation with combo-key cancellation.
/// Ignores synthetic injected events (LLKHF_INJECTED) so our own Ctrl+V never causes false cancels.
/// </summary>
public sealed class GlobalHotkeyHook : IDisposable
{
    private const int WH_KEYBOARD_LL = 13;
    private const int WM_KEYDOWN = 0x0100;
    private const int WM_KEYUP = 0x0101;
    private const int WM_SYSKEYDOWN = 0x0104;
    private const int WM_SYSKEYUP = 0x0105;
    private const uint LLKHF_INJECTED = 0x10;

    private const int VK_RMENU = 0xA5;    // Right Alt
    private const int VK_RCONTROL = 0xA3; // Right Ctrl
    private const int VK_LCONTROL = 0xA2; // Left Ctrl
    private const int VK_F13 = 0x7C;      // F13

    private delegate IntPtr LowLevelKeyboardProc(int nCode, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct KBDLLHOOKSTRUCT
    {
        public uint vkCode;
        public uint scanCode;
        public uint flags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr SetWindowsHookEx(int idHook, LowLevelKeyboardProc lpfn, IntPtr hMod, uint dwThreadId);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UnhookWindowsHookEx(IntPtr hhk);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr GetModuleHandle(string? lpModuleName);

    public event Action? OnHotkeyDown;
    public event Action? OnHotkeyUp;
    public event Action? OnHotkeyCancel;

    private readonly LowLevelKeyboardProc _proc;
    private IntPtr _hookId = IntPtr.Zero;
    private PushToTalkKey _hotkey = PushToTalkKey.RightAlt;
    private bool _isDown;
    private bool _cancelled;

    public GlobalHotkeyHook()
    {
        _proc = HookCallback;
    }

    public void SetHotkey(PushToTalkKey key)
    {
        _hotkey = key;
        _isDown = false;
        _cancelled = false;
    }

    public void Start()
    {
        if (_hookId != IntPtr.Zero) return;
        using var curProcess = Process.GetCurrentProcess();
        using var curModule = curProcess.MainModule;
        _hookId = SetWindowsHookEx(WH_KEYBOARD_LL, _proc, GetModuleHandle(curModule?.ModuleName), 0);
    }

    public void Stop()
    {
        if (_hookId != IntPtr.Zero)
        {
            UnhookWindowsHookEx(_hookId);
            _hookId = IntPtr.Zero;
        }
    }

    public void Dispose() => Stop();

    private int TargetVkCode => _hotkey switch
    {
        PushToTalkKey.RightAlt => VK_RMENU,
        PushToTalkKey.RightCtrl => VK_RCONTROL,
        PushToTalkKey.LeftCtrl => VK_LCONTROL,
        PushToTalkKey.F13 => VK_F13,
        _ => VK_RMENU
    };

    private IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0)
        {
            var kb = Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(lParam);
            if ((kb.flags & LLKHF_INJECTED) == 0)
            {
                int msg = wParam.ToInt32();
                bool isDownMsg = msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN;
                bool isUpMsg = msg == WM_KEYUP || msg == WM_SYSKEYUP;

                if (kb.vkCode == (uint)TargetVkCode)
                {
                    if (isDownMsg && !_isDown)
                    {
                        _isDown = true;
                        _cancelled = false;
                        OnHotkeyDown?.Invoke();
                    }
                    else if (isUpMsg && _isDown)
                    {
                        _isDown = false;
                        if (!_cancelled)
                        {
                            OnHotkeyUp?.Invoke();
                        }
                        _cancelled = false;
                    }
                }
                else if (_isDown && isDownMsg && !_cancelled)
                {
                    // Pressing another key while holding Push-to-Talk cancels dictation cleanly
                    _cancelled = true;
                    OnHotkeyCancel?.Invoke();
                }
            }
        }
        return CallNextHookEx(_hookId, nCode, wParam, lParam);
    }
}

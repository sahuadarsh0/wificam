using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.UI.Xaml;

namespace WifiCam.Desktop;

public partial class App : Application
{
    private const string SingleInstanceMutexName = "Global\\WifiCamStudio_SingleInstance_Mutex";
    internal const string ShowExistingWindowMessageName = "WifiCamStudio_ShowExistingWindow";
    private static readonly nint HwndBroadcast = (nint)0xFFFF;

    private static Mutex? _instanceMutex;
    private Window? _window;

    public App()
    {
        InitializeComponent();
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        bool createdNew;
        try
        {
            _instanceMutex = new Mutex(initiallyOwned: true, SingleInstanceMutexName, out createdNew);
        }
        catch (UnauthorizedAccessException)
        {
            createdNew = false;
        }

        // Belt-and-suspenders: also check if any other WifiCam.Desktop process is already running
        // (catches old instances launched before the Mutex was introduced).
        var currentPid = Environment.ProcessId;
        var others = Process.GetProcessesByName("WifiCam.Desktop")
            .Where(p => p.Id != currentPid)
            .ToArray();

        if (!createdNew || others.Length > 0)
        {
            uint showMsg = RegisterWindowMessageW(ShowExistingWindowMessageName);
            if (showMsg != 0)
            {
                PostMessageW(HwndBroadcast, showMsg, 0, nint.Zero);
            }
            _instanceMutex?.Dispose();
            _instanceMutex = null;
            Environment.Exit(0);
            return;
        }

        _window = new MainWindow();
        _window.Closed += (_, _) =>
        {
            try { _instanceMutex?.ReleaseMutex(); } catch { }
            _instanceMutex?.Dispose();
            _instanceMutex = null;
        };
        _window.Activate();
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint RegisterWindowMessageW(string lpString);

    [DllImport("user32.dll")]
    private static extern bool PostMessageW(nint hWnd, uint msg, nuint wParam, nint lParam);
}

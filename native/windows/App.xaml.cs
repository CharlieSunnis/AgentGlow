using System.Drawing;
using System.IO;
using System.Windows;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace AgentGlow.Windows;

public partial class App : System.Windows.Application
{
    private Mutex? _singleInstanceMutex;
    private WinLampEngine? _lampEngine;
    private StateAndHookManager? _stateManager;
    private Forms.NotifyIcon? _trayIcon;
    private MainWindow? _mainWindow;
    private readonly Dictionary<AgentState, Icon> _trayIcons = new();

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        DispatcherUnhandledException += (_, args) =>
        {
            LogCrash(args.Exception);
            args.Handled = true;
        };
        AppDomain.CurrentDomain.UnhandledException += (_, args) =>
        {
            if (args.ExceptionObject is Exception ex) LogCrash(ex);
        };

        try
        {
            _singleInstanceMutex = new Mutex(true, "AgentGlow_SingleInstance_Win11", out bool createdNew);
            if (!createdNew)
            {
                Shutdown();
                return;
            }

            _lampEngine = new WinLampEngine();
            _stateManager = new StateAndHookManager();

            _stateManager.StateChanged += state =>
            {
                _lampEngine.SetState(state);
                Dispatcher.Invoke(() => UpdateTray(state));
            };

            _lampEngine.Start();
            _stateManager.StartServer(4789);

            SetupTrayIcon();

            _mainWindow = new MainWindow(_lampEngine, _stateManager);
            bool startHidden = e.Args.Any(a => a.Equals("--hidden", StringComparison.OrdinalIgnoreCase));
            if (!startHidden)
            {
                _mainWindow.Show();
            }
        }
        catch (Exception ex)
        {
            LogCrash(ex);
            System.Windows.MessageBox.Show(
                $"AgentGlow 启动失败：{ex.Message}\n日志已保存至 %LOCALAPPDATA%\\AgentGlow\\crash.log",
                "AgentGlow",
                MessageBoxButton.OK,
                MessageBoxImage.Error);
            Shutdown(1);
        }
    }

    private static void LogCrash(Exception ex)
    {
        try
        {
            var dir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "AgentGlow");
            Directory.CreateDirectory(dir);
            File.AppendAllText(
                Path.Combine(dir, "crash.log"),
                $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {ex}\n\n");
        }
        catch { }
    }

    private void SetupTrayIcon()
    {
        _trayIcons[AgentState.Idle] = CreateDotIcon(Color.Gray);
        _trayIcons[AgentState.Working] = CreateDotIcon(Color.MediumSpringGreen);
        _trayIcons[AgentState.Waiting] = CreateDotIcon(Color.Orange);
        _trayIcons[AgentState.Done] = CreateDotIcon(Color.LightSeaGreen);
        _trayIcons[AgentState.Error] = CreateDotIcon(Color.Crimson);

        _trayIcon = new Forms.NotifyIcon
        {
            Visible = true,
            Text = "AgentGlow — Win11 动态光效助手",
            Icon = _trayIcons[AgentState.Idle]
        };

        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("打开 AgentGlow 控制台", null, (_, _) => ShowMainWindow());
        menu.Items.Add("归还 Win11 系统默认灯效", null, (_, _) => _stateManager?.Reset());
        menu.Items.Add("打开 Win11 动态光效设置", null, (_, _) => StateAndHookManager.OpenWin11DynamicLightingSettings());
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("完全退出（归还系统灯效）", null, (_, _) => ExitCleanly());

        _trayIcon.ContextMenuStrip = menu;
        _trayIcon.DoubleClick += (_, _) => ShowMainWindow();
    }

    private void UpdateTray(AgentState state)
    {
        if (_trayIcon is null) return;
        if (_trayIcons.TryGetValue(state, out var icon))
        {
            _trayIcon.Icon = icon;
        }
        _trayIcon.Text = $"AgentGlow — {state}";
    }

    private static Icon CreateDotIcon(Color color)
    {
        using var bmp = new Bitmap(16, 16);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        using var brush = new SolidBrush(color);
        g.FillEllipse(brush, 2, 2, 12, 12);
        return Icon.FromHandle(bmp.GetHicon());
    }

    private void ShowMainWindow()
    {
        if (_mainWindow is null) return;
        _mainWindow.Show();
        if (_mainWindow.WindowState == WindowState.Minimized)
            _mainWindow.WindowState = WindowState.Normal;
        _mainWindow.Activate();
    }

    public void ExitCleanly()
    {
        _trayIcon?.Dispose();
        _lampEngine?.Dispose();
        _stateManager?.Dispose();
        _singleInstanceMutex?.ReleaseMutex();
        Shutdown();
    }
}

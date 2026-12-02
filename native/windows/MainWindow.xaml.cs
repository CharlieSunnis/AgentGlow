using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Border = System.Windows.Controls.Border;
using Brushes = System.Windows.Media.Brushes;
using Button = System.Windows.Controls.Button;
using CheckBox = System.Windows.Controls.CheckBox;
using Color = System.Windows.Media.Color;
using Orientation = System.Windows.Controls.Orientation;
using Rectangle = System.Windows.Shapes.Rectangle;
using SolidColorBrush = System.Windows.Media.SolidColorBrush;

namespace AgentGlow.Windows;

public partial class MainWindow : Window
{
    private readonly WinLampEngine _engine;
    private readonly StateAndHookManager _stateManager;
    private readonly DispatcherTimer _simTimer;
    private readonly Rectangle[,] _keyCells = new Rectangle[3, 11];
    private readonly float[,] _keyDists = new float[3, 11];
    private readonly List<LightGroup> _priorityOrder = new() { LightGroup.Peripheral, LightGroup.Chassis, LightGroup.Custom };
    private readonly HashSet<LightGroup> _enabledGroups = new() { LightGroup.Peripheral, LightGroup.Chassis, LightGroup.Custom };
    private long _simStartTicks = Environment.TickCount64;

    public MainWindow(WinLampEngine engine, StateAndHookManager stateManager)
    {
        // CRITICAL: assign fields BEFORE InitializeComponent() so XAML Checked events never hit null!
        _engine = engine;
        _stateManager = stateManager;

        InitializeComponent();

        InitKeyboardGrid();
        RenderPriorityControls();
        RefreshAgentsList();

        AutoStartCheck.IsChecked = StateAndHookManager.IsAutoStartEnabled();

        _stateManager.StateChanged += st => Dispatcher.Invoke(() => OnStateChanged(st));
        _engine.DevicesChanged += () => Dispatcher.Invoke(RefreshDeviceCount);

        _simTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(33) };
        _simTimer.Tick += (_, _) => UpdateKeyboardPreview();
        _simTimer.Start();

        RefreshDeviceCount();
        OnStateChanged(_stateManager.EffectiveState);
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        // Minimize to system tray instead of quitting
        e.Cancel = true;
        Hide();
    }

    private void InitKeyboardGrid()
    {
        KeyboardGrid.Children.Clear();
        for (int r = 0; r < 3; r++)
        {
            for (int c = 0; c < 11; c++)
            {
                float dx = (c - 5f) / 5f;
                float dy = (r - 1f) / 1f;
                _keyDists[r, c] = Math.Clamp(MathF.Sqrt(dx * dx * 0.85f + dy * dy * 0.15f), 0f, 1f);
                var rect = new Rectangle
                {
                    Margin = new Thickness(1.5),
                    RadiusX = 2,
                    RadiusY = 2,
                    Fill = new SolidColorBrush(Color.FromRgb(39, 39, 42))
                };
                _keyCells[r, c] = rect;
                KeyboardGrid.Children.Add(rect);
            }
        }
    }

    private void UpdateKeyboardPreview()
    {
        double t = (Environment.TickCount64 - _simStartTicks) / 1000.0;
        var st = _stateManager.EffectiveState;
        for (int r = 0; r < 3; r++)
        {
            for (int c = 0; c < 11; c++)
            {
                var wc = WinLampEngine.EvaluateSpatialColor(st, _keyDists[r, c], t);
                _keyCells[r, c].Fill = new SolidColorBrush(Color.FromRgb(wc.R, wc.G, wc.B));
            }
        }
    }

    private void OnStateChanged(AgentState st)
    {
        _simStartTicks = Environment.TickCount64;
        (StateTitleText.Text, StateDescText.Text) = st switch
        {
            AgentState.Working => ("运行中 (WORKING)", "当前灯语：中点扩散光效（示意可以离开）"),
            AgentState.Waiting => ("等待决策 (WAITING)", "当前灯语：快速收缩三次到中点（示意快速决策）"),
            AgentState.Done => ("任务完成 (DONE)", "当前灯语：周围收缩至中点（示意靠近验收）"),
            AgentState.Error => ("异常报错 (ERROR)", "当前灯语：收缩 + 扩散交替波（红橙警报）"),
            _ => ("空闲 (IDLE)", "当前灯语：已归还 Win11 系统默认灯效")
        };
    }

    private void RefreshDeviceCount()
    {
        if (!string.IsNullOrEmpty(_engine.InitError))
        {
            DeviceCountText.Text = $"Win11 动态光效未就绪 ({_engine.InitError})";
            return;
        }
        DeviceCountText.Text = $"已发现 {_engine.KnownDeviceCount} 个动态光效设备";
    }

    private void RenderPriorityControls()
    {
        PriorityListPanel.Children.Clear();
        for (int i = 0; i < _priorityOrder.Count; i++)
        {
            int idx = i;
            var group = _priorityOrder[i];
            string label = group switch
            {
                LightGroup.Peripheral => "外设灯源（键盘/鼠标/耳机）",
                LightGroup.Chassis => "主机光源（机箱/主板/显卡/内存）",
                _ => "自定义灯源（灯带/氛围灯）"
            };

            var row = new DockPanel { Margin = new Thickness(0, 0, 0, 6) };
            var cb = new CheckBox
            {
                Content = $"{i + 1}. {label}",
                IsChecked = _enabledGroups.Contains(group),
                Foreground = Brushes.White,
                VerticalAlignment = VerticalAlignment.Center
            };
            cb.Checked += (_, _) => { _enabledGroups.Add(group); PushPriority(); };
            cb.Unchecked += (_, _) => { _enabledGroups.Remove(group); PushPriority(); };
            DockPanel.SetDock(cb, Dock.Left);
            row.Children.Add(cb);

            var btns = new StackPanel { Orientation = Orientation.Horizontal };
            var up = new Button { Content = "↑", Width = 24, Margin = new Thickness(0, 0, 4, 0), IsEnabled = i > 0 };
            up.Click += (_, _) => MovePriority(idx, -1);
            var down = new Button { Content = "↓", Width = 24, IsEnabled = i < _priorityOrder.Count - 1 };
            down.Click += (_, _) => MovePriority(idx, 1);
            btns.Children.Add(up);
            btns.Children.Add(down);
            DockPanel.SetDock(btns, Dock.Right);
            row.Children.Add(btns);

            PriorityListPanel.Children.Add(row);
        }
    }

    private void MovePriority(int idx, int delta)
    {
        int target = idx + delta;
        if (target < 0 || target >= _priorityOrder.Count) return;
        (_priorityOrder[idx], _priorityOrder[target]) = (_priorityOrder[target], _priorityOrder[idx]);
        RenderPriorityControls();
        PushPriority();
    }

    private void PushPriority()
    {
        if (_engine is null || ApplyAllCheck is null) return;
        _engine.UpdatePriority(_priorityOrder.ToArray(), _enabledGroups, ApplyAllCheck.IsChecked == true);
    }

    private void RefreshAgentsList()
    {
        AgentsList.Items.Clear();
        foreach (var item in StateAndHookManager.ListAgents())
        {
            var row = new Border
            {
                Background = new SolidColorBrush(Color.FromRgb(15, 15, 18)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(39, 39, 42)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(10, 6, 10, 6),
                Margin = new Thickness(0, 0, 0, 6)
            };
            var dock = new DockPanel();
            var status = item.Installed ? "已接入" : (item.Detected ? "已检测 · 未接入" : "未接入");
            var txt = new TextBlock
            {
                Text = $"{item.Name}  [{status}]",
                Foreground = item.Installed ? Brushes.LightGreen : Brushes.LightGray,
                VerticalAlignment = VerticalAlignment.Center
            };
            DockPanel.SetDock(txt, Dock.Left);
            dock.Children.Add(txt);

            var btn = new Button
            {
                Content = item.Installed ? "重新写入" : "一键接入",
                Padding = new Thickness(10, 2, 10, 2)
            };
            string id = item.Id;
            btn.Click += (_, _) => { StateAndHookManager.InstallAgent(id); RefreshAgentsList(); };
            DockPanel.SetDock(btn, Dock.Right);
            dock.Children.Add(btn);

            row.Child = dock;
            AgentsList.Items.Add(row);
        }
    }

    private void ToggleActiveBtn_Click(object sender, RoutedEventArgs e)
    {
        bool next = !_engine.HardwareActive;
        _engine.SetHardwareActive(next);
        ToggleActiveBtn.Content = next ? "停止接管并归还系统" : "开启光源接管";
    }

    private void TestWorking_Click(object sender, RoutedEventArgs e) => _stateManager.Report("manual", AgentState.Working);
    private void TestWaiting_Click(object sender, RoutedEventArgs e) => _stateManager.Report("manual", AgentState.Waiting);
    private void TestDone_Click(object sender, RoutedEventArgs e) => _stateManager.Report("manual", AgentState.Done);
    private void TestError_Click(object sender, RoutedEventArgs e) => _stateManager.Report("manual", AgentState.Error);
    private void TestIdle_Click(object sender, RoutedEventArgs e) => _stateManager.Reset();
    private void OpenWinLighting_Click(object sender, RoutedEventArgs e) => StateAndHookManager.OpenWin11DynamicLightingSettings();
    private void PriorityOption_Changed(object sender, RoutedEventArgs e) => PushPriority();
    private void AutoStartCheck_Changed(object sender, RoutedEventArgs e)
    {
        if (!IsLoaded) return;
        StateAndHookManager.SetAutoStart(AutoStartCheck.IsChecked == true);
    }
    private void InstallAllAgents_Click(object sender, RoutedEventArgs e) { StateAndHookManager.InstallAllMainstream(); RefreshAgentsList(); }
}

using System.Collections.Concurrent;
using System.Numerics;
using Windows.Devices.Enumeration;
using Windows.Devices.Lights;
using WinColor = Windows.UI.Color;

namespace AgentGlow.Windows;

public enum AgentState
{
    Idle,
    Working,
    Waiting,
    Done,
    Error
}

public enum LightGroup
{
    Peripheral,
    Chassis,
    Custom
}

public sealed record LampDeviceInfo(string Id, string Name, LightGroup Group, int LampCount);

internal sealed record ActiveLampRecord(
    string Id,
    string Name,
    LightGroup Group,
    LampArray Array,
    float[] NormalizedDistances
);

public sealed class WinLampEngine : IDisposable
{
    private readonly ConcurrentDictionary<string, DeviceInformation> _knownInfos = new();
    private readonly ConcurrentDictionary<string, ActiveLampRecord> _activeDevices = new();
    private readonly object _lock = new();

    private DeviceWatcher? _watcher;
    private CancellationTokenSource? _cts;
    private Task? _renderTask;

    private bool _hardwareActive = true;
    private AgentState _currentState = AgentState.Idle;
    private LightGroup[] _priority = { LightGroup.Peripheral, LightGroup.Chassis, LightGroup.Custom };
    private HashSet<LightGroup> _enabledGroups = new() { LightGroup.Peripheral, LightGroup.Chassis, LightGroup.Custom };
    private bool _applyAllEnabled = true;
    private long _stateStartTicks = Environment.TickCount64;

    public event Action? DevicesChanged;

    public bool HardwareActive => _hardwareActive;
    public LightGroup[] Priority => _priority;
    public HashSet<LightGroup> EnabledGroups => new(_enabledGroups);
    public bool ApplyAllEnabled => _applyAllEnabled;

    public List<LampDeviceInfo> GetDevices()
    {
        return _activeDevices.Values
            .Select(d => new LampDeviceInfo(d.Id, d.Name, d.Group, d.Array.LampCount))
            .ToList();
    }

    public int KnownDeviceCount => _knownInfos.Count;

    public string? InitError { get; private set; }

    public void Start()
    {
        if (_watcher is not null) return;

        try
        {
            var selector = LampArray.GetDeviceSelector();
            _watcher = DeviceInformation.CreateWatcher(selector);
            _watcher.Added += async (_, info) =>
            {
                _knownInfos[info.Id] = info;
                if (_hardwareActive && _currentState != AgentState.Idle)
                {
                    await AttachAsync(info);
                }
                DevicesChanged?.Invoke();
            };
            _watcher.Removed += (sender, update) =>
            {
                _knownInfos.TryRemove(update.Id, out _);
                if (_activeDevices.TryRemove(update.Id, out var rec))
                {
                    SafeDispose(rec);
                }
                DevicesChanged?.Invoke();
            };
            _watcher.Start();

            _cts = new CancellationTokenSource();
            _renderTask = Task.Run(() => RenderLoopAsync(_cts.Token));
        }
        catch (Exception ex)
        {
            InitError = ex.Message;
        }
    }

    public void SetHardwareActive(bool active)
    {
        lock (_lock)
        {
            _hardwareActive = active;
        }
        if (!active)
        {
            ReleaseAllHandles();
        }
        else if (_currentState != AgentState.Idle)
        {
            _ = AttachAllKnownAsync();
        }
    }

    public void SetState(AgentState state)
    {
        bool changed;
        lock (_lock)
        {
            changed = _currentState != state;
            _currentState = state;
            if (changed) _stateStartTicks = Environment.TickCount64;
        }

        if (state == AgentState.Idle)
        {
            // Immediately release all LampArray handles so Windows 11 restores system default lighting
            ReleaseAllHandles();
        }
        else if (_hardwareActive)
        {
            _ = AttachAllKnownAsync();
        }
    }

    public void UpdatePriority(LightGroup[] priority, IEnumerable<LightGroup> enabled, bool applyAll)
    {
        lock (_lock)
        {
            if (priority.Length > 0) _priority = priority;
            _enabledGroups = enabled.ToHashSet();
            _applyAllEnabled = applyAll;
        }
    }

    private async Task AttachAllKnownAsync()
    {
        foreach (var info in _knownInfos.Values)
        {
            if (!_activeDevices.ContainsKey(info.Id))
            {
                await AttachAsync(info);
            }
        }
        DevicesChanged?.Invoke();
    }

    private async Task AttachAsync(DeviceInformation info)
    {
        try
        {
            var array = await LampArray.FromIdAsync(info.Id);
            if (array is null || !array.IsConnected || array.LampCount <= 0) return;

            var group = Classify(array.LampArrayKind);
            var dists = ComputeNormalizedDistances(array);
            _activeDevices[info.Id] = new ActiveLampRecord(info.Id, info.Name, group, array, dists);
        }
        catch
        {
            // Device busy or disconnected
        }
    }

    private void ReleaseAllHandles()
    {
        var keys = _activeDevices.Keys.ToList();
        foreach (var k in keys)
        {
            if (_activeDevices.TryRemove(k, out var rec))
            {
                SafeDispose(rec);
            }
        }
        GC.Collect();
    }

    private static void SafeDispose(ActiveLampRecord rec)
    {
        try
        {
            rec.Array.IsEnabled = true;
        }
        catch
        {
            // ignore
        }
    }

    private static LightGroup Classify(LampArrayKind kind) => kind switch
    {
        LampArrayKind.Chassis => LightGroup.Chassis,
        LampArrayKind.Keyboard
            or LampArrayKind.Mouse
            or LampArrayKind.GameController
            or LampArrayKind.Peripheral => LightGroup.Peripheral,
        _ => LightGroup.Custom
    };

    private static float[] ComputeNormalizedDistances(LampArray array)
    {
        int count = array.LampCount;
        var positions = new Vector3[count];
        var min = new Vector3(float.MaxValue);
        var max = new Vector3(float.MinValue);

        for (int i = 0; i < count; i++)
        {
            var p = array.GetLampInfo(i).Position;
            positions[i] = p;
            min = Vector3.Min(min, p);
            max = Vector3.Max(max, p);
        }

        var center = (min + max) * 0.5f;
        var maxDist = 0.0001f;
        var dists = new float[count];
        for (int i = 0; i < count; i++)
        {
            float d = Vector3.Distance(positions[i], center);
            dists[i] = d;
            if (d > maxDist) maxDist = d;
        }
        for (int i = 0; i < count; i++)
        {
            dists[i] = Math.Clamp(dists[i] / maxDist, 0f, 1f);
        }
        return dists;
    }

    private async Task RenderLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            bool active;
            AgentState state;
            LightGroup[] priority;
            HashSet<LightGroup> enabled;
            bool applyAll;
            double t;

            lock (_lock)
            {
                active = _hardwareActive;
                state = _currentState;
                priority = _priority;
                enabled = _enabledGroups;
                applyAll = _applyAllEnabled;
                t = (Environment.TickCount64 - _stateStartTicks) / 1000.0;
            }

            if (active && state != AgentState.Idle && !_activeDevices.IsEmpty)
            {
                var targets = SelectTargets(priority, enabled, applyAll);
                foreach (var dev in targets)
                {
                    RenderFrame(dev, state, t);
                }
            }

            try
            {
                await Task.Delay(33, ct);
            }
            catch (TaskCanceledException)
            {
                break;
            }
        }
    }

    private List<ActiveLampRecord> SelectTargets(LightGroup[] priority, HashSet<LightGroup> enabled, bool applyAll)
    {
        var all = _activeDevices.Values.ToList();
        var selected = new List<ActiveLampRecord>();
        foreach (var g in priority)
        {
            if (!enabled.Contains(g)) continue;
            var groupDevs = all.Where(d => d.Group == g).ToList();
            if (groupDevs.Count == 0) continue;
            selected.AddRange(groupDevs);
            if (!applyAll) break;
        }
        return selected;
    }

    private static void RenderFrame(ActiveLampRecord dev, AgentState state, double t)
    {
        try
        {
            int count = dev.NormalizedDistances.Length;
            var colors = new WinColor[count];
            var indices = new int[count];
            for (int i = 0; i < count; i++)
            {
                indices[i] = i;
                colors[i] = EvaluateSpatialColor(state, dev.NormalizedDistances[i], t);
            }
            dev.Array.SetColorsForIndices(colors, indices);
        }
        catch
        {
            // ignore transient disconnect
        }
    }

    public static WinColor EvaluateSpatialColor(AgentState state, float d, double t)
    {
        switch (state)
        {
            case AgentState.Working:
            {
                // 中点扩散光效 (0 -> 1)：示意可以离开
                float wavePos = (float)((t % 1.8) / 1.8);
                float k = Math.Clamp(0.08f + Gaussian(d, wavePos, 0.22f) * 0.92f, 0f, 1f);
                return Rgb(16 * k, 210 * k, 155 * k);
            }
            case AgentState.Waiting:
            {
                // 快速收缩三次到中点 (1 -> 0 × 3)：示意快速决策
                double cycle = t % 2.0;
                if (cycle < 1.05)
                {
                    float wavePos = 1.0f - (float)((cycle % 0.35) / 0.35);
                    float k = Gaussian(d, wavePos, 0.18f);
                    return Rgb(255 * k, 175 * k, 18 * k);
                }
                float dot = Math.Clamp((0.25f - d) * 4.0f, 0f, 1f) * 0.35f;
                return Rgb(245 * dot, 160 * dot, 20 * dot);
            }
            case AgentState.Done:
            {
                // 周围收缩至中点 (1 -> 0)：示意靠近验收
                float wavePos = 1.0f - (float)((t % 1.5) / 1.5);
                float k = Math.Clamp((1.0f - d) * 0.14f + Gaussian(d, wavePos, 0.20f) * 0.90f, 0f, 1f);
                return Rgb(40 * k, 255 * k, 150 * k);
            }
            case AgentState.Error:
            {
                // 收缩 + 扩散交替波：强烈警报
                double cycle = t % 1.1;
                bool shrinking = cycle < 0.55;
                float phase = (float)((cycle % 0.55) / 0.55);
                float wavePos = shrinking ? (1.0f - phase) : phase;
                float k = Math.Clamp(0.12f + Gaussian(d, wavePos, 0.24f) * 0.88f, 0f, 1f);
                return shrinking ? Rgb(255 * k, 32 * k, 32 * k) : Rgb(255 * k, 95 * k, 15 * k);
            }
            default:
                return WinColor.FromArgb(255, 39, 39, 42);
        }
    }

    private static float Gaussian(float d, float center, float width)
    {
        float diff = d - center;
        return MathF.Exp(-(diff * diff) / (2f * width * width));
    }

    private static WinColor Rgb(float r, float g, float b) =>
        WinColor.FromArgb(255, (byte)Math.Clamp(r, 0, 255), (byte)Math.Clamp(g, 0, 255), (byte)Math.Clamp(b, 0, 255));

    public void Dispose()
    {
        _cts?.Cancel();
        _watcher?.Stop();
        ReleaseAllHandles();
    }
}

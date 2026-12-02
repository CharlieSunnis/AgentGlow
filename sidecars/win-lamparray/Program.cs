using System.Collections.Concurrent;
using System.Numerics;
using System.Text.Json;
using System.Text.Json.Serialization;
using Windows.Devices.Enumeration;
using Windows.Devices.Lights;
using Windows.UI;

namespace AgentGlow.WinLight;

public enum LightGroup
{
    Chassis,
    Peripheral,
    Custom
}

public sealed record LampDeviceRecord(
    string Id,
    string Name,
    LightGroup Group,
    LampArray Array,
    float[] NormalizedDistances // 0.0 = center, 1.0 = farthest corner
);

public sealed class CommandMessage
{
    [JsonPropertyName("cmd")]
    public string Cmd { get; set; } = "";

    [JsonPropertyName("state")]
    public string? State { get; set; }

    [JsonPropertyName("priority")]
    public string[]? Priority { get; set; }

    [JsonPropertyName("enabledGroups")]
    public string[]? EnabledGroups { get; set; }

    [JsonPropertyName("applyAllEnabled")]
    public bool? ApplyAllEnabled { get; set; }
}

internal static class Program
{
    private static readonly ConcurrentDictionary<string, LampDeviceRecord> Devices = new();
    private static readonly object ConfigLock = new();

    private static string _currentState = "idle";
    private static LightGroup[] _priority = { LightGroup.Peripheral, LightGroup.Chassis, LightGroup.Custom };
    private static HashSet<LightGroup> _enabledGroups = new() { LightGroup.Peripheral, LightGroup.Chassis, LightGroup.Custom };
    private static bool _applyAllEnabled = true;
    private static long _stateStartTicks = Environment.TickCount64;
    private static volatile bool _running = true;

    public static async Task Main()
    {
        Console.OutputEncoding = System.Text.Encoding.UTF8;
        EmitEvent(new { type = "ready", version = "1.0.0" });

        // Start HID LampArray watcher for hot-plugging
        var selector = LampArray.GetDeviceSelector();
        var watcher = DeviceInformation.CreateWatcher(selector);

        watcher.Added += async (_, info) => await TryAttachDeviceAsync(info);
        watcher.Removed += (_, update) =>
        {
            if (Devices.TryRemove(update.Id, out var rec))
            {
                SafeReleaseDevice(rec);
                EmitDeviceList();
            }
        };
        watcher.Start();

        // Start 30 FPS spatial animation loop
        var renderTask = Task.Run(RenderLoopAsync);

        // Read JSON line commands from Electron main process over stdin
        while (_running)
        {
            var line = await Console.In.ReadLineAsync();
            if (line is null) break;
            if (string.IsNullOrWhiteSpace(line)) continue;

            try
            {
                var msg = JsonSerializer.Deserialize<CommandMessage>(line);
                if (msg is null) continue;
                HandleCommand(msg);
            }
            catch (Exception ex)
            {
                EmitEvent(new { type = "error", message = ex.Message });
            }
        }

        _running = false;
        watcher.Stop();
        await renderTask;
        ReleaseAllToSystem();
    }

    private static void HandleCommand(CommandMessage msg)
    {
        lock (ConfigLock)
        {
            switch (msg.Cmd)
            {
                case "state":
                    var next = (msg.State ?? "idle").Trim().ToLowerInvariant();
                    if (next != _currentState)
                    {
                        _currentState = next;
                        _stateStartTicks = Environment.TickCount64;
                        if (_currentState == "idle")
                        {
                            ReleaseAllToSystem();
                        }
                    }
                    break;

                case "config":
                    if (msg.Priority is { Length: > 0 })
                    {
                        _priority = msg.Priority
                            .Select(ParseGroup)
                            .Distinct()
                            .ToArray();
                    }
                    if (msg.EnabledGroups is not null)
                    {
                        _enabledGroups = msg.EnabledGroups.Select(ParseGroup).ToHashSet();
                    }
                    if (msg.ApplyAllEnabled.HasValue)
                    {
                        _applyAllEnabled = msg.ApplyAllEnabled.Value;
                    }
                    break;

                case "list":
                    EmitDeviceList();
                    break;

                case "quit":
                    _running = false;
                    break;
            }
        }
    }

    private static async Task TryAttachDeviceAsync(DeviceInformation info)
    {
        try
        {
            var lampArray = await LampArray.FromIdAsync(info.Id);
            if (lampArray is null || !lampArray.IsConnected || lampArray.LampCount <= 0)
            {
                return;
            }

            var group = ClassifyLampArray(lampArray.LampArrayKind);
            var distances = ComputeNormalizedDistances(lampArray);
            var rec = new LampDeviceRecord(info.Id, info.Name, group, lampArray, distances);
            Devices[info.Id] = rec;
            EmitDeviceList();
        }
        catch (Exception ex)
        {
            EmitEvent(new { type = "warn", message = $"Attach failed ({info.Name}): {ex.Message}" });
        }
    }

    private static LightGroup ClassifyLampArray(LampArrayKind kind)
    {
        return kind switch
        {
            LampArrayKind.Chassis => LightGroup.Chassis,
            LampArrayKind.Keyboard
                or LampArrayKind.Mouse
                or LampArrayKind.Headset
                or LampArrayKind.Microphone
                or LampArrayKind.Gamepad
                or LampArrayKind.Peripheral => LightGroup.Peripheral,
            _ => LightGroup.Custom
        };
    }

    private static LightGroup ParseGroup(string raw) => raw.Trim().ToLowerInvariant() switch
    {
        "chassis" => LightGroup.Chassis,
        "peripheral" => LightGroup.Peripheral,
        _ => LightGroup.Custom
    };

    private static string GroupKey(LightGroup g) => g switch
    {
        LightGroup.Chassis => "chassis",
        LightGroup.Peripheral => "peripheral",
        _ => "custom"
    };

    /// <summary>
    /// Computes each lamp's normalized radial distance [0.0 .. 1.0] from the geometric center of the device.
    /// Enables true center-out expansion and edge-in convergence on keyboards, chassis, and LED strips.
    /// </summary>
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

    private static async Task RenderLoopAsync()
    {
        const int frameMs = 33; // ~30 FPS smooth spatial animation
        while (_running)
        {
            string state;
            LightGroup[] priority;
            HashSet<LightGroup> enabled;
            bool applyAll;
            double elapsedSec;

            lock (ConfigLock)
            {
                state = _currentState;
                priority = _priority;
                enabled = _enabledGroups;
                applyAll = _applyAllEnabled;
                elapsedSec = (Environment.TickCount64 - _stateStartTicks) / 1000.0;
            }

            if (state != "idle" && !Devices.IsEmpty)
            {
                var targets = SelectTargetDevices(priority, enabled, applyAll);
                foreach (var dev in targets)
                {
                    RenderSpatialFrame(dev, state, elapsedSec);
                }
            }

            await Task.Delay(frameMs);
        }
    }

    private static List<LampDeviceRecord> SelectTargetDevices(
        LightGroup[] priority,
        HashSet<LightGroup> enabled,
        bool applyAll)
    {
        var all = Devices.Values.ToList();
        var selected = new List<LampDeviceRecord>();

        foreach (var group in priority)
        {
            if (!enabled.Contains(group)) continue;
            var groupDevices = all.Where(d => d.Group == group).ToList();
            if (groupDevices.Count == 0) continue;

            selected.AddRange(groupDevices);
            if (!applyAll)
            {
                // Strict priority mode: only drive the highest-priority group that has connected hardware
                break;
            }
        }

        return selected;
    }

    /// <summary>
    /// Renders spatial keyboard/LampArray effects:
    /// - working: 中点扩散光效（示意用户可以安心离开）
    /// - waiting: 周围收缩至中点（示意用户靠近主机）
    /// - done:    快速收缩三次到中点（示意用户快速进行下一步）
    /// - error:   收缩 + 扩散交替波（强烈警报）
    /// </summary>
    private static void RenderSpatialFrame(LampDeviceRecord dev, string state, double t)
    {
        try
        {
            int count = dev.NormalizedDistances.Length;
            var colors = new Color[count];
            var indices = new int[count];

            for (int i = 0; i < count; i++)
            {
                indices[i] = i;
                float d = dev.NormalizedDistances[i]; // 0 = center, 1 = outer edge
                colors[i] = EvaluatePixel(state, d, t);
            }

            dev.Array.SetColorsForIndices(colors, indices);
        }
        catch
        {
            // Ignore transient disconnect errors; watcher will clean up
        }
    }

    private static Color EvaluatePixel(string state, float d, double t)
    {
        switch (state)
        {
            case "working":
            {
                // 中点扩散光效 (0 -> 1, cycle 1.8s): calm emerald-cyan wave radiating outward
                float wavePos = (float)((t % 1.8) / 1.8);
                float intensity = GaussianWave(d, wavePos, 0.22f);
                float baseGlow = 0.08f;
                float k = Math.Clamp(baseGlow + intensity * 0.92f, 0f, 1f);
                return ColorFromRgb(16 * k, 210 * k, 155 * k);
            }

            case "waiting":
            {
                // 快速收缩三次到中点 (3 rapid 0.35s inward pulses + 0.95s rest = 2.0s cycle): warm amber-gold urgency
                double cycle = t % 2.0;
                if (cycle < 1.05)
                {
                    float pulsePhase = (float)((cycle % 0.35) / 0.35);
                    float wavePos = 1.0f - pulsePhase; // 1 -> 0 rapid convergence
                    float intensity = GaussianWave(d, wavePos, 0.18f);
                    return ColorFromRgb(255 * intensity, 175 * intensity, 18 * intensity);
                }
                else
                {
                    float dot = Math.Clamp((0.25f - d) * 4.0f, 0f, 1f) * 0.35f;
                    return ColorFromRgb(245 * dot, 160 * dot, 20 * dot);
                }
            }

            case "done":
            {
                // 周围收缩至中点 (1 -> 0, cycle 1.5s): calm emerald-green converging inward
                float wavePos = 1.0f - (float)((t % 1.5) / 1.5);
                float intensity = GaussianWave(d, wavePos, 0.20f);
                float centerBeacon = (1.0f - d) * 0.14f;
                float k = Math.Clamp(centerBeacon + intensity * 0.90f, 0f, 1f);
                return ColorFromRgb(40 * k, 255 * k, 150 * k);
            }

            case "error":
            {
                // 收缩 + 扩散交替 (0.55s inward + 0.55s outward = 1.1s cycle): crimson/orange alert
                double cycle = t % 1.1;
                bool shrinking = cycle < 0.55;
                float phase = (float)((cycle % 0.55) / 0.55);
                float wavePos = shrinking ? (1.0f - phase) : phase;
                float intensity = GaussianWave(d, wavePos, 0.24f);
                float k = Math.Clamp(0.12f + intensity * 0.88f, 0f, 1f);
                return shrinking
                    ? ColorFromRgb(255 * k, 32 * k, 32 * k)
                    : ColorFromRgb(255 * k, 95 * k, 15 * k);
            }

            default:
                return Color.FromArgb(255, 0, 0, 0);
        }
    }

    private static float GaussianWave(float d, float center, float width)
    {
        float diff = d - center;
        return MathF.Exp(-(diff * diff) / (2f * width * width));
    }

    private static Color ColorFromRgb(float r, float g, float b)
    {
        return Color.FromArgb(
            255,
            (byte)Math.Clamp(r, 0f, 255f),
            (byte)Math.Clamp(g, 0f, 255f),
            (byte)Math.Clamp(b, 0f, 255f));
    }

    private static void SafeReleaseDevice(LampDeviceRecord rec)
    {
        try
        {
            // Release LampArray exclusive control so Windows Dynamic Lighting restores system effect
            (rec.Array as IDisposable)?.Dispose();
        }
        catch
        {
            // ignore
        }
    }

    private static void ReleaseAllToSystem()
    {
        // Re-enumerate cleanly when leaving idle; disposing handles immediately returns control to Windows
        var ids = Devices.Keys.ToList();
        foreach (var id in ids)
        {
            if (Devices.TryGetValue(id, out var rec))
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
        }
    }

    private static void EmitDeviceList()
    {
        var list = Devices.Values.Select(d => new
        {
            id = d.Id,
            name = d.Name,
            group = GroupKey(d.Group),
            lampCount = d.Array.LampCount
        }).ToArray();

        EmitEvent(new { type = "devices", devices = list });
    }

    private static void EmitEvent(object payload)
    {
        Console.WriteLine(JsonSerializer.Serialize(payload));
        Console.Out.Flush();
    }
}

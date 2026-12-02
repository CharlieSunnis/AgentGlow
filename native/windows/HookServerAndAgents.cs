using System.Diagnostics;
using System.IO;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Win32;

namespace AgentGlow.Windows;

public sealed record AgentEventEntry(DateTime Timestamp, string Agent, AgentState State, string Detail);
public sealed record AgentHookInfo(string Id, string Name, string ConfigPath, bool Detected, bool Installed);

public sealed class StateAndHookManager : IDisposable
{
    private readonly Dictionary<string, (string Agent, AgentState State, DateTime UpdatedAt)> _sessions = new();
    private readonly List<AgentEventEntry> _logs = new();
    private readonly object _lock = new();
    private HttpListener? _listener;
    private CancellationTokenSource? _cts;

    public event Action<AgentState>? StateChanged;
    public event Action? LogsUpdated;

    public AgentState EffectiveState { get; private set; } = AgentState.Idle;

    public List<AgentEventEntry> GetLogs()
    {
        lock (_lock) return _logs.Take(20).ToList();
    }

    public void StartServer(int port = 4789)
    {
        try
        {
            _listener = new HttpListener();
            _listener.Prefixes.Add($"http://127.0.0.1:{port}/");
            _listener.Start();
            _cts = new CancellationTokenSource();
            _ = Task.Run(() => ListenLoopAsync(_cts.Token));
        }
        catch
        {
            // Port busy
        }
    }

    public void Report(string agent, AgentState state, string sessionId = "default", string detail = "")
    {
        AgentState next;
        lock (_lock)
        {
            var key = $"{agent}:{sessionId}";
            if (state == AgentState.Idle) _sessions.Remove(key);
            else _sessions[key] = (agent, state, DateTime.Now);

            _logs.Insert(0, new AgentEventEntry(DateTime.Now, agent, state, detail));
            if (_logs.Count > 40) _logs.RemoveRange(40, _logs.Count - 40);

            next = RecomputeLocked();
            EffectiveState = next;
        }
        StateChanged?.Invoke(next);
        LogsUpdated?.Invoke();
    }

    public void Reset()
    {
        lock (_lock)
        {
            _sessions.Clear();
            EffectiveState = AgentState.Idle;
        }
        StateChanged?.Invoke(AgentState.Idle);
        LogsUpdated?.Invoke();
    }

    private AgentState RecomputeLocked()
    {
        var now = DateTime.Now;
        foreach (var k in _sessions.Keys.ToList())
        {
            var s = _sessions[k];
            var age = (now - s.UpdatedAt).TotalSeconds;
            if ((s.State == AgentState.Done && age > 60) || age > 1800)
                _sessions.Remove(k);
        }

        int Score(AgentState st) => st switch
        {
            AgentState.Error => 4,
            AgentState.Waiting => 3,
            AgentState.Working => 2,
            AgentState.Done => 1,
            _ => 0
        };

        var best = AgentState.Idle;
        foreach (var s in _sessions.Values)
            if (Score(s.State) > Score(best)) best = s.State;
        return best;
    }

    private async Task ListenLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested && _listener is { IsListening: true })
        {
            try
            {
                var ctx = await _listener.GetContextAsync();
                _ = Task.Run(() => HandleHttp(ctx), ct);
            }
            catch
            {
                break;
            }
        }
    }

    private void HandleHttp(HttpListenerContext ctx)
    {
        try
        {
            var path = ctx.Request.Url?.AbsolutePath ?? "/";
            if (path == "/status")
            {
                WriteJson(ctx.Response, 200, $"{{\"ok\":true,\"effectiveState\":\"{EffectiveState.ToString().ToLowerInvariant()}\"}}");
                return;
            }
            if (path == "/reset")
            {
                Reset();
                WriteJson(ctx.Response, 200, "{\"ok\":true,\"effectiveState\":\"idle\"}");
                return;
            }
            if (path.StartsWith("/state/"))
            {
                var raw = path["/state/".Length..].Trim('/');
                if (Enum.TryParse<AgentState>(raw, true, out var st))
                {
                    Report("http", st);
                    WriteJson(ctx.Response, 200, $"{{\"ok\":true,\"state\":\"{st.ToString().ToLowerInvariant()}\"}}");
                    return;
                }
            }
            if (ctx.Request.HttpMethod == "POST" && path == "/hook")
            {
                using var reader = new StreamReader(ctx.Request.InputStream, Encoding.UTF8);
                var body = reader.ReadToEnd();
                var doc = JsonNode.Parse(body);
                var rawState = doc?["state"]?.GetValue<string>() ?? "";
                if (Enum.TryParse<AgentState>(rawState, true, out var st))
                {
                    var agent = doc?["agent"]?.GetValue<string>() ?? "agent";
                    var session = doc?["session"]?.GetValue<string>() ?? "default";
                    var detail = doc?["detail"]?.GetValue<string>() ?? "";
                    Report(agent, st, session, detail);
                    WriteJson(ctx.Response, 200, "{\"ok\":true}");
                    return;
                }
            }
            WriteJson(ctx.Response, 404, "{\"ok\":false}");
        }
        catch
        {
            try { ctx.Response.Close(); } catch { }
        }
    }

    private static void WriteJson(HttpListenerResponse res, int code, string json)
    {
        var bytes = Encoding.UTF8.GetBytes(json);
        res.StatusCode = code;
        res.ContentType = "application/json; charset=utf-8";
        res.ContentLength64 = bytes.Length;
        res.OutputStream.Write(bytes, 0, bytes.Length);
        res.Close();
    }

    // --- Windows Registry Auto-Start ---
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string AppRegName = "AgentGlow";

    public static bool IsAutoStartEnabled()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKey, false);
        return key?.GetValue(AppRegName) is string s && !string.IsNullOrEmpty(s);
    }

    public static void SetAutoStart(bool enabled)
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKey, true);
        if (key is null) return;
        if (enabled)
        {
            var exe = Environment.ProcessPath ?? "";
            if (!string.IsNullOrEmpty(exe))
                key.SetValue(AppRegName, $"\"{exe}\" --hidden");
        }
        else
        {
            key.DeleteValue(AppRegName, false);
        }
    }

    public static void OpenWin11DynamicLightingSettings()
    {
        Process.Start(new ProcessStartInfo("ms-settings:personalization-lighting") { UseShellExecute = true });
    }

    // --- Mainstream 6-Agent One-Click Hook Installer (PowerShell zero-dependency reporter) ---
    private static readonly string Home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    private static readonly string ReporterPath = Path.Combine(Home, ".agentglow", "report.ps1");

    public static void EnsureReporter()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(ReporterPath)!);
        const string ps1 = """
param([string]$Agent="agent",[string]$State="working",[string]$Format="empty")
$ErrorActionPreference="SilentlyContinue"
try {
  $body = @{ agent=$Agent; state=$State; session="default"; detail="" } | ConvertTo-Json -Compress
  Invoke-RestMethod -Uri "http://127.0.0.1:4789/hook" -Method Post -ContentType "application/json" -Body $body -TimeoutSec 1 | Out-Null
} catch {}
if ($Format -eq "cursor") { Write-Output '{"continue":true}' }
elseif ($Format -eq "gemini") { Write-Output '{"decision":"allow"}' }
else { Write-Output '{}' }
exit 0
""";
        File.WriteAllText(ReporterPath, ps1, Encoding.UTF8);
    }

    private static string PsCmd(string agent, string state, string fmt = "empty") =>
        $"powershell -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File \"{ReporterPath}\" {agent} {state} {fmt}";

    public static List<AgentHookInfo> ListAgents()
    {
        bool HasMarker(string p) => File.Exists(p) && File.ReadAllText(p).Contains("agentglow");
        var agy = Path.Combine(Home, ".gemini", "config", "hooks.json");
        var claude = Path.Combine(Home, ".claude", "settings.json");
        var cursor = Path.Combine(Home, ".cursor", "hooks.json");
        var gemini = Path.Combine(Home, ".gemini", "settings.json");
        var codex = Path.Combine(Home, ".codex", "config.toml");
        var windsurf = Path.Combine(Home, ".codeium", "windsurf", "hooks.json");

        return new List<AgentHookInfo>
        {
            new("antigravity", "Antigravity (AGY)", agy, Directory.Exists(Path.Combine(Home, ".gemini")), HasMarker(agy)),
            new("claude-code", "Claude Code", claude, Directory.Exists(Path.Combine(Home, ".claude")), HasMarker(claude)),
            new("cursor", "Cursor", cursor, Directory.Exists(Path.Combine(Home, ".cursor")), HasMarker(cursor)),
            new("gemini-cli", "Gemini CLI", gemini, Directory.Exists(Path.Combine(Home, ".gemini")), HasMarker(gemini)),
            new("codex", "OpenAI Codex CLI", codex, Directory.Exists(Path.Combine(Home, ".codex")), HasMarker(codex)),
            new("windsurf", "Windsurf (Cascade)", windsurf, Directory.Exists(Path.Combine(Home, ".codeium", "windsurf")), HasMarker(windsurf))
        };
    }

    public static void InstallAllMainstream()
    {
        EnsureReporter();
        foreach (var item in ListAgents())
        {
            if (item.Detected || item.Id is "antigravity" or "claude-code" or "cursor")
                InstallAgent(item.Id);
        }
    }

    public static void InstallAgent(string id)
    {
        EnsureReporter();
        var item = ListAgents().FirstOrDefault(x => x.Id == id);
        if (item is null) return;
        Directory.CreateDirectory(Path.GetDirectoryName(item.ConfigPath)!);

        if (id == "codex")
        {
            const string begin = "# >>> agentglow-begin >>>";
            const string end = "# <<< agentglow-end <<<";
            var content = File.Exists(item.ConfigPath) ? File.ReadAllText(item.ConfigPath) : "";
            var escaped = ReporterPath.Replace("\\", "\\\\");
            var block = $"{begin}\nnotify = [\"powershell\", \"-NoProfile\", \"-WindowStyle\", \"Hidden\", \"-File\", \"{escaped}\", \"codex\", \"done\", \"empty\"]\n{end}\n";
            if (!content.Contains(begin))
                File.WriteAllText(item.ConfigPath, string.IsNullOrWhiteSpace(content) ? block : content.TrimEnd() + "\n\n" + block);
            return;
        }

        var root = File.Exists(item.ConfigPath)
            ? (JsonNode.Parse(File.ReadAllText(item.ConfigPath)) as JsonObject ?? new JsonObject())
            : new JsonObject();

        static JsonArray MergeHook(JsonObject hooks, string eventName, JsonObject entry)
        {
            var arr = new JsonArray();
            if (hooks[eventName] is JsonArray existing)
            {
                foreach (var node in existing)
                {
                    if (node is not null && !node.ToJsonString().Contains("agentglow"))
                        arr.Add(node.DeepClone());
                }
            }
            arr.Add(entry);
            return arr;
        }

        if (id == "antigravity")
        {
            root["agentglow"] = new JsonObject
            {
                ["enabled"] = true,
                ["PreInvocation"] = new JsonArray(new JsonObject { ["type"] = "command", ["command"] = PsCmd("antigravity", "working"), ["timeout"] = 5 }),
                ["Stop"] = new JsonArray(new JsonObject { ["type"] = "command", ["command"] = PsCmd("antigravity", "done"), ["timeout"] = 5 })
            };
        }
        else if (id == "claude-code")
        {
            var hooks = root["hooks"] as JsonObject ?? new JsonObject();
            hooks["UserPromptSubmit"] = MergeHook(hooks, "UserPromptSubmit", new JsonObject { ["matcher"] = "", ["hooks"] = new JsonArray(new JsonObject { ["type"] = "command", ["command"] = PsCmd("claude-code", "working") }) });
            hooks["Notification"] = MergeHook(hooks, "Notification", new JsonObject { ["matcher"] = "", ["hooks"] = new JsonArray(new JsonObject { ["type"] = "command", ["command"] = PsCmd("claude-code", "waiting") }) });
            hooks["Stop"] = MergeHook(hooks, "Stop", new JsonObject { ["matcher"] = "", ["hooks"] = new JsonArray(new JsonObject { ["type"] = "command", ["command"] = PsCmd("claude-code", "done") }) });
            hooks["PostToolUseFailure"] = MergeHook(hooks, "PostToolUseFailure", new JsonObject { ["matcher"] = "", ["hooks"] = new JsonArray(new JsonObject { ["type"] = "command", ["command"] = PsCmd("claude-code", "error") }) });
            root["hooks"] = hooks;
        }
        else if (id == "cursor")
        {
            root["version"] ??= 1;
            var hooks = root["hooks"] as JsonObject ?? new JsonObject();
            hooks["beforeSubmitPrompt"] = MergeHook(hooks, "beforeSubmitPrompt", new JsonObject { ["command"] = PsCmd("cursor", "working", "cursor") });
            hooks["stop"] = MergeHook(hooks, "stop", new JsonObject { ["command"] = PsCmd("cursor", "done") });
            root["hooks"] = hooks;
        }
        else if (id == "gemini-cli")
        {
            var hooks = root["hooks"] as JsonObject ?? new JsonObject();
            hooks["BeforeAgent"] = MergeHook(hooks, "BeforeAgent", new JsonObject { ["matcher"] = "", ["hooks"] = new JsonArray(new JsonObject { ["name"] = "agentglow-before", ["type"] = "command", ["command"] = PsCmd("gemini-cli", "working", "gemini"), ["timeout"] = 3000 }) });
            hooks["Notification"] = MergeHook(hooks, "Notification", new JsonObject { ["matcher"] = "", ["hooks"] = new JsonArray(new JsonObject { ["name"] = "agentglow-notify", ["type"] = "command", ["command"] = PsCmd("gemini-cli", "waiting"), ["timeout"] = 3000 }) });
            hooks["AfterAgent"] = MergeHook(hooks, "AfterAgent", new JsonObject { ["matcher"] = "", ["hooks"] = new JsonArray(new JsonObject { ["name"] = "agentglow-after", ["type"] = "command", ["command"] = PsCmd("gemini-cli", "done", "gemini"), ["timeout"] = 3000 }) });
            root["hooks"] = hooks;
        }
        else if (id == "windsurf")
        {
            var hooks = root["hooks"] as JsonObject ?? new JsonObject();
            hooks["pre_user_prompt"] = MergeHook(hooks, "pre_user_prompt", new JsonObject { ["command"] = PsCmd("windsurf", "working") });
            hooks["post_cascade_response"] = MergeHook(hooks, "post_cascade_response", new JsonObject { ["command"] = PsCmd("windsurf", "done") });
            root["hooks"] = hooks;
        }

        File.WriteAllText(item.ConfigPath, root.ToJsonString(new JsonSerializerOptions { WriteIndented = true }) + "\n");
    }

    public void Dispose()
    {
        _cts?.Cancel();
        _listener?.Close();
    }
}

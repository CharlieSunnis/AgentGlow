import Foundation

struct AgentIntegrationInfo: Identifiable {
    let id: String
    let name: String
    let description: String
    let configPath: String
    let detected: Bool
    let installed: Bool
    let events: [String]
}

final class AgentIntegrationManager: ObservableObject {
    @Published private(set) var items: [AgentIntegrationInfo] = []

    private let home = NSHomeDirectory()
    private let marker = "agentglow"

    private var reporterPath: String { "\(home)/.agentglow/report.py" }
    private var antigravityPath: String { "\(home)/.gemini/config/hooks.json" }
    private var claudePath: String { "\(home)/.claude/settings.json" }
    private var cursorPath: String { "\(home)/.cursor/hooks.json" }
    private var geminiPath: String { "\(home)/.gemini/settings.json" }
    private var codexPath: String { "\(home)/.codex/config.toml" }
    private var windsurfPath: String { "\(home)/.codeium/windsurf/hooks.json" }

    init() {
        refresh()
    }

    func refresh() {
        let fm = FileManager.default
        items = [
            AgentIntegrationInfo(
                id: "antigravity",
                name: "Antigravity (AGY)",
                description: "Google Antigravity 全局生命周期 Hooks（PreInvocation 运行 / Stop 完成）",
                configPath: antigravityPath,
                detected: fm.fileExists(atPath: "\(home)/.gemini/antigravity") || fm.fileExists(atPath: "\(home)/.gemini/config"),
                installed: fileContainsMarker(antigravityPath),
                events: ["PreInvocation", "Stop"]
            ),
            AgentIntegrationInfo(
                id: "claude-code",
                name: "Claude Code",
                description: "Anthropic 终端 Coding Agent（运行 / 等待决策 / 完成 / 报错）",
                configPath: claudePath,
                detected: fm.fileExists(atPath: "\(home)/.claude"),
                installed: fileContainsMarker(claudePath),
                events: ["UserPromptSubmit", "Notification", "Stop", "PostToolUseFailure"]
            ),
            AgentIntegrationInfo(
                id: "cursor",
                name: "Cursor",
                description: "AI IDE，支持提交 Prompt 与 Agent 任务完成自动上报",
                configPath: cursorPath,
                detected: fm.fileExists(atPath: "\(home)/.cursor"),
                installed: fileContainsMarker(cursorPath),
                events: ["beforeSubmitPrompt", "stop"]
            ),
            AgentIntegrationInfo(
                id: "gemini-cli",
                name: "Gemini CLI",
                description: "Google Gemini CLI 终端代理（BeforeAgent / Notification / AfterAgent）",
                configPath: geminiPath,
                detected: fm.fileExists(atPath: "\(home)/.gemini"),
                installed: fileContainsMarker(geminiPath),
                events: ["BeforeAgent", "Notification", "AfterAgent"]
            ),
            AgentIntegrationInfo(
                id: "codex",
                name: "OpenAI Codex CLI",
                description: "OpenAI 终端 Coding Agent，通过 config.toml notify 回报任务完成",
                configPath: codexPath,
                detected: fm.fileExists(atPath: "\(home)/.codex"),
                installed: fileContainsMarker(codexPath),
                events: ["notify (agent-turn-complete)"]
            ),
            AgentIntegrationInfo(
                id: "windsurf",
                name: "Windsurf (Cascade)",
                description: "Codeium AI IDE，支持 Cascade 对话开始与完成钩子",
                configPath: windsurfPath,
                detected: fm.fileExists(atPath: "\(home)/.codeium/windsurf"),
                installed: fileContainsMarker(windsurfPath),
                events: ["pre_user_prompt", "post_cascade_response"]
            )
        ]
    }

    func installAll() {
        ensureReporter()
        for item in items where item.detected || ["antigravity", "claude-code", "cursor"].contains(item.id) {
            install(id: item.id)
        }
        refresh()
    }

    func install(id: String) {
        ensureReporter()
        switch id {
        case "antigravity":
            var json = readJson(antigravityPath)
            json["agentglow"] = [
                "enabled": true,
                "PreInvocation": [["type": "command", "command": cmd("antigravity", "working", "empty"), "timeout": 5]],
                "Stop": [["type": "command", "command": cmd("antigravity", "done", "empty"), "timeout": 5]]
            ]
            writeJson(antigravityPath, json)

        case "claude-code":
            var json = readJson(claudePath)
            var hooks = (json["hooks"] as? [String: Any]) ?? [:]
            for (ev, st) in [("UserPromptSubmit", "working"), ("Notification", "waiting"), ("Stop", "done"), ("PostToolUseFailure", "error")] {
                var arr = cleanedArray(hooks[ev])
                arr.append(["matcher": "", "hooks": [["type": "command", "command": cmd("claude-code", st, "empty")]]])
                hooks[ev] = arr
            }
            json["hooks"] = hooks
            writeJson(claudePath, json)

        case "cursor":
            var json = readJson(cursorPath)
            if json["version"] == nil { json["version"] = 1 }
            var hooks = (json["hooks"] as? [String: Any]) ?? [:]
            for (ev, st, fmt) in [("beforeSubmitPrompt", "working", "cursor"), ("stop", "done", "empty")] {
                var arr = cleanedArray(hooks[ev])
                arr.append(["command": cmd("cursor", st, fmt)])
                hooks[ev] = arr
            }
            json["hooks"] = hooks
            writeJson(cursorPath, json)

        case "gemini-cli":
            var json = readJson(geminiPath)
            var hooks = (json["hooks"] as? [String: Any]) ?? [:]
            for (ev, st, fmt) in [("BeforeAgent", "working", "gemini"), ("Notification", "waiting", "empty"), ("AfterAgent", "done", "gemini")] {
                var arr = cleanedArray(hooks[ev])
                arr.append(["matcher": "", "hooks": [["name": "agentglow-\(ev.lowercased())", "type": "command", "command": cmd("gemini-cli", st, fmt), "timeout": 3000]]])
                hooks[ev] = arr
            }
            json["hooks"] = hooks
            writeJson(geminiPath, json)

        case "codex":
            let begin = "# >>> agentglow-begin >>>"
            let end = "# <<< agentglow-end <<<"
            var content = (try? String(contentsOfFile: codexPath, encoding: .utf8)) ?? ""
            content = removeBlock(content, begin: begin, end: end)
            let block = "\(begin)\nnotify = [\"/usr/bin/python3\", \"\(reporterPath)\", \"codex\", \"done\", \"empty\"]\n\(end)\n"
            let next = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? block : "\(content.trimmingCharacters(in: .whitespacesAndNewlines))\n\n\(block)"
            writeText(codexPath, next)

        case "windsurf":
            var json = readJson(windsurfPath)
            var hooks = (json["hooks"] as? [String: Any]) ?? [:]
            for (ev, st) in [("pre_user_prompt", "working"), ("post_cascade_response", "done")] {
                var arr = cleanedArray(hooks[ev])
                arr.append(["command": cmd("windsurf", st, "empty")])
                hooks[ev] = arr
            }
            json["hooks"] = hooks
            writeJson(windsurfPath, json)

        default:
            break
        }
        refresh()
    }

    func uninstall(id: String) {
        switch id {
        case "antigravity":
            var json = readJson(antigravityPath)
            json.removeValue(forKey: "agentglow")
            writeJson(antigravityPath, json)
        case "claude-code":
            stripJsonHooks(claudePath)
        case "cursor":
            stripJsonHooks(cursorPath)
        case "gemini-cli":
            stripJsonHooks(geminiPath)
        case "windsurf":
            stripJsonHooks(windsurfPath)
        case "codex":
            if let content = try? String(contentsOfFile: codexPath, encoding: .utf8) {
                let cleaned = removeBlock(content, begin: "# >>> agentglow-begin >>>", end: "# <<< agentglow-end <<<")
                writeText(codexPath, cleaned.isEmpty ? "" : cleaned + "\n")
            }
        default:
            break
        }
        refresh()
    }

    private func cmd(_ agent: String, _ state: String, _ fmt: String) -> String {
        "/usr/bin/python3 \(reporterPath) \(agent) \(state) \(fmt)"
    }

    private func ensureReporter() {
        let script = """
#!/usr/bin/env python3
import json, select, sys, urllib.request

agent = sys.argv[1] if len(sys.argv) > 1 else "agent"
state = sys.argv[2] if len(sys.argv) > 2 else "working"
fmt = sys.argv[3] if len(sys.argv) > 3 else "empty"

raw = ""
try:
    if not sys.stdin.isatty():
        ready, _, _ = select.select([sys.stdin], [], [], 0.05)
        if ready:
            raw = sys.stdin.read()
except Exception:
    pass

session, detail = "default", ""
try:
    data = json.loads(raw or (sys.argv[4] if len(sys.argv) > 4 else "{}"))
    session = str(data.get("conversationId") or data.get("session_id") or data.get("conversation_id") or data.get("cwd") or "default")
    detail = str(data.get("hookEventName") or data.get("hook_event_name") or data.get("type") or data.get("notification_type") or "")
except Exception:
    pass

try:
    payload = json.dumps({"agent": agent, "state": state, "session": session, "detail": detail}).encode("utf-8")
    req = urllib.request.Request("http://127.0.0.1:4789/hook", data=payload, headers={"Content-Type": "application/json"}, method="POST")
    urllib.request.urlopen(req, timeout=0.3).read()
except Exception:
    pass

if fmt == "cursor":
    sys.stdout.write('{"continue":true}\\n')
elif fmt == "gemini":
    sys.stdout.write('{"decision":"allow"}\\n')
else:
    sys.stdout.write('{}\\n')
sys.stdout.flush()
sys.exit(0)
"""
        writeText(reporterPath, script)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: reporterPath)
    }

    private func fileContainsMarker(_ path: String) -> Bool {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        return s.contains(marker)
    }

    private func readJson(_ path: String) -> [String: Any] {
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private func writeJson(_ path: String, _ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else { return }
        writeText(path, str + "\n")
    }

    private func writeText(_ path: String, _ content: String) {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? content.write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func cleanedArray(_ value: Any?) -> [Any] {
        guard let arr = value as? [Any] else { return [] }
        return arr.filter { item in
            guard let data = try? JSONSerialization.data(withJSONObject: item),
                  let str = String(data: data, encoding: .utf8) else { return true }
            return !str.contains(marker)
        }
    }

    private func stripJsonHooks(_ path: String) {
        guard FileManager.default.fileExists(atPath: path) else { return }
        var json = readJson(path)
        if var hooks = json["hooks"] as? [String: Any] {
            for k in Array(hooks.keys) {
                let cleaned = cleanedArray(hooks[k])
                if cleaned.isEmpty { hooks.removeValue(forKey: k) } else { hooks[k] = cleaned }
            }
            json["hooks"] = hooks
        }
        writeJson(path, json)
    }

    private func removeBlock(_ content: String, begin: String, end: String) -> String {
        guard let r1 = content.range(of: begin), let r2 = content.range(of: end) else { return content }
        var copy = content
        copy.removeSubrange(r1.lowerBound..<r2.upperBound)
        return copy.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

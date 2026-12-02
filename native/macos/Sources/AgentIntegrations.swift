import Foundation

struct AgentIntegrationInfo: Identifiable {
    let id: String
    let name: String
    let configPath: String
    let detected: Bool
    let installed: Bool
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
        // Auto-upgrade ~/.agentglow/report.py on launch if any integration is already active
        if items.contains(where: { $0.installed }) || FileManager.default.fileExists(atPath: reporterPath) {
            ensureReporter()
        }
    }

    func refresh() {
        let fm = FileManager.default
        items = [
            AgentIntegrationInfo(
                id: "antigravity",
                name: "Antigravity",
                configPath: antigravityPath,
                detected: fm.fileExists(atPath: "\(home)/.gemini/antigravity") || fm.fileExists(atPath: "\(home)/.gemini/config"),
                installed: fileContainsMarker(antigravityPath)
            ),
            AgentIntegrationInfo(
                id: "claude-code",
                name: "Claude Code",
                configPath: claudePath,
                detected: fm.fileExists(atPath: "\(home)/.claude"),
                installed: fileContainsMarker(claudePath)
            ),
            AgentIntegrationInfo(
                id: "cursor",
                name: "Cursor",
                configPath: cursorPath,
                detected: fm.fileExists(atPath: "\(home)/.cursor"),
                installed: fileContainsMarker(cursorPath)
            ),
            AgentIntegrationInfo(
                id: "gemini-cli",
                name: "Gemini CLI",
                configPath: geminiPath,
                detected: fm.fileExists(atPath: "\(home)/.gemini"),
                installed: fileContainsMarker(geminiPath)
            ),
            AgentIntegrationInfo(
                id: "codex",
                name: "Codex CLI",
                configPath: codexPath,
                detected: fm.fileExists(atPath: "\(home)/.codex"),
                installed: fileContainsMarker(codexPath)
            ),
            AgentIntegrationInfo(
                id: "windsurf",
                name: "Windsurf",
                configPath: windsurfPath,
                detected: fm.fileExists(atPath: "\(home)/.codeium/windsurf"),
                installed: fileContainsMarker(windsurfPath)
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
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            let next = trimmed.isEmpty ? block : "\(trimmed)\n\n\(block)"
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
            guard FileManager.default.fileExists(atPath: antigravityPath) else { break }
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
        let quotedPath = reporterPath.contains(" ") ? "\"\(reporterPath)\"" : reporterPath
        return "/usr/bin/python3 \(quotedPath) \(agent) \(state) \(fmt)"
    }

    private func ensureReporter() {
        let script = """
#!/usr/bin/env python3
import json, os, select, sys, time, urllib.request

agent = sys.argv[1] if len(sys.argv) > 1 else "agent"
state = sys.argv[2] if len(sys.argv) > 2 else "working"
fmt = sys.argv[3] if len(sys.argv) > 3 else "empty"

# Non-blocking bounded stdin read: never hangs even if caller keeps pipe open without EOF
chunks = []
try:
    fd = sys.stdin.fileno()
    if not os.isatty(fd):
        os.set_blocking(fd, False)
        deadline = time.monotonic() + 0.08
        while time.monotonic() < deadline:
            rem = max(0.0, deadline - time.monotonic())
            ready, _, _ = select.select([fd], [], [], min(0.02, rem))
            if not ready:
                if chunks:
                    break
                continue
            data = os.read(fd, 65536)
            if not data:
                break
            chunks.append(data)
            if len(b"".join(chunks)) > 131072:
                break
except Exception:
    pass

raw = b"".join(chunks).decode("utf-8", errors="replace")
session, detail = "default", ""
skip_send = False

try:
    data = json.loads(raw or (sys.argv[4] if len(sys.argv) > 4 else "{}"))
    session = str(
        data.get("conversationId")
        or data.get("session_id")
        or data.get("conversation_id")
        or data.get("cwd")
        or "default"
    )
    ntype = str(data.get("notification_type") or data.get("type") or "")
    detail = str(data.get("hookEventName") or data.get("hook_event_name") or ntype or "")

    # Ignore Claude Code's 60s idle_prompt notification so it doesn't falsely trigger 'waiting'
    if state == "waiting" and ntype == "idle_prompt":
        state = "idle"
    elif ntype == "auth_success":
        skip_send = True
except Exception:
    pass

if not skip_send:
    try:
        payload = json.dumps({"agent": agent, "state": state, "session": session, "detail": detail}).encode("utf-8")
        req = urllib.request.Request(
            "http://127.0.0.1:4789/hook",
            data=payload,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        urllib.request.urlopen(req, timeout=0.25).read()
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
        guard let r1 = content.range(of: begin), let r2 = content.range(of: end), r1.lowerBound <= r2.upperBound else {
            return content
        }
        var copy = content
        copy.removeSubrange(r1.lowerBound..<r2.upperBound)
        return copy.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

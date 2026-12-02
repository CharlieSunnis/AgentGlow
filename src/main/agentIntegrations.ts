import fs from 'fs'
import os from 'os'
import path from 'path'

export type AgentId =
  | 'antigravity'
  | 'claude-code'
  | 'cursor'
  | 'gemini-cli'
  | 'codex'
  | 'windsurf'

export interface AgentIntegrationStatus {
  id: AgentId
  name: string
  description: string
  configPath: string
  detected: boolean
  installed: boolean
  events: string[]
}

const REPORTER_DIR = path.join(os.homedir(), '.agentglow')
const MAC_REPORTER_PATH = path.join(REPORTER_DIR, 'report.py')
const WIN_REPORTER_PATH = path.join(REPORTER_DIR, 'report.ps1')
const MARKER = 'agentglow'

/**
 * Writes a zero-dependency, GUI-shell-safe hook reporter:
 * - macOS: /usr/bin/python3 ~/.agentglow/report.py (never relies on fnm/nvm PATH!)
 * - Windows: powershell ~/.agentglow/report.ps1 (built into every Windows 11 machine!)
 */
export function ensureReporterScript(port = 4789): string {
  fs.mkdirSync(REPORTER_DIR, { recursive: true })

  if (process.platform === 'win32') {
    const ps1 = `param(
  [string]$Agent = "agent",
  [string]$State = "working",
  [string]$Format = "empty"
)
$ErrorActionPreference = "SilentlyContinue"
$session = "default"
$detail = ""
try {
  $body = @{ agent = $Agent; state = $State; session = $session; detail = $detail } | ConvertTo-Json -Compress
  Invoke-RestMethod -Uri "http://127.0.0.1:${port}/hook" -Method Post -ContentType "application/json" -Body $body -TimeoutSec 1 | Out-Null
} catch {}
if ($Format -eq "cursor") {
  Write-Output '{"continue":true}'
} elseif ($Format -eq "gemini") {
  Write-Output '{"decision":"allow"}'
} else {
  Write-Output '{}'
}
exit 0
`
    fs.writeFileSync(WIN_REPORTER_PATH, ps1, 'utf8')
    return WIN_REPORTER_PATH
  }

  const py = `#!/usr/bin/env python3
import json
import select
import sys
import urllib.request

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

session = "default"
detail = ""
try:
    data = json.loads(raw or (sys.argv[4] if len(sys.argv) > 4 else "{}"))
    session = str(
        data.get("conversationId")
        or data.get("session_id")
        or data.get("conversation_id")
        or data.get("cwd")
        or "default"
    )
    detail = str(
        data.get("hookEventName")
        or data.get("hook_event_name")
        or data.get("type")
        or data.get("notification_type")
        or ""
    )
except Exception:
    pass

try:
    payload = json.dumps(
        {"agent": agent, "state": state, "session": session, "detail": detail}
    ).encode("utf-8")
    req = urllib.request.Request(
        "http://127.0.0.1:${port}/hook",
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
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
`
  fs.writeFileSync(MAC_REPORTER_PATH, py, { mode: 0o755 })
  return MAC_REPORTER_PATH
}

function cmdFor(
  agent: AgentId,
  state: string,
  format: 'empty' | 'cursor' | 'gemini' = 'empty'
): string {
  if (process.platform === 'win32') {
    return `powershell -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "${WIN_REPORTER_PATH}" ${agent} ${state} ${format}`
  }
  const escaped = MAC_REPORTER_PATH.includes(' ') ? `"${MAC_REPORTER_PATH}"` : MAC_REPORTER_PATH
  return `/usr/bin/python3 ${escaped} ${agent} ${state} ${format}`
}

function readJsonSafe(filePath: string): Record<string, unknown> {
  if (!fs.existsSync(filePath)) return {}
  try {
    const raw = fs.readFileSync(filePath, 'utf8').trim()
    return raw ? (JSON.parse(raw) as Record<string, unknown>) : {}
  } catch {
    return {}
  }
}

function writeJsonSafe(filePath: string, data: Record<string, unknown>): void {
  fs.mkdirSync(path.dirname(filePath), { recursive: true })
  fs.writeFileSync(filePath, JSON.stringify(data, null, 2) + '\n', 'utf8')
}

function containsMarker(filePath: string): boolean {
  if (!fs.existsSync(filePath)) return false
  try {
    return fs.readFileSync(filePath, 'utf8').includes(MARKER)
  } catch {
    return false
  }
}

// --- 1. Antigravity (~/.gemini/config/hooks.json) ---
const ANTIGRAVITY_PATH = path.join(os.homedir(), '.gemini', 'config', 'hooks.json')

function installAntigravity(): void {
  ensureReporterScript()
  const json = readJsonSafe(ANTIGRAVITY_PATH)
  json.agentglow = {
    enabled: true,
    PreInvocation: [
      {
        type: 'command',
        command: cmdFor('antigravity', 'working', 'empty'),
        timeout: 5
      }
    ],
    Stop: [
      {
        type: 'command',
        command: cmdFor('antigravity', 'done', 'empty'),
        timeout: 5
      }
    ]
  }
  writeJsonSafe(ANTIGRAVITY_PATH, json)
}

function uninstallAntigravity(): void {
  if (!fs.existsSync(ANTIGRAVITY_PATH)) return
  const json = readJsonSafe(ANTIGRAVITY_PATH)
  delete json.agentglow
  writeJsonSafe(ANTIGRAVITY_PATH, json)
}

// --- 2. Claude Code (~/.claude/settings.json) ---
const CLAUDE_PATH = path.join(os.homedir(), '.claude', 'settings.json')

function installClaude(): void {
  ensureReporterScript()
  const json = readJsonSafe(CLAUDE_PATH)
  const hooks = (json.hooks as Record<string, unknown[]>) || {}

  const entries: Array<[string, string]> = [
    ['UserPromptSubmit', 'working'],
    ['Notification', 'waiting'],
    ['Stop', 'done'],
    ['PostToolUseFailure', 'error']
  ]

  for (const [eventName, state] of entries) {
    const existing = Array.isArray(hooks[eventName]) ? hooks[eventName] : []
    const cleaned = existing.filter((item) => !JSON.stringify(item).includes(MARKER))
    cleaned.push({
      matcher: '',
      hooks: [
        {
          type: 'command',
          command: cmdFor('claude-code', state, 'empty')
        }
      ]
    })
    hooks[eventName] = cleaned
  }

  json.hooks = hooks
  writeJsonSafe(CLAUDE_PATH, json)
}

function uninstallClaude(): void {
  if (!fs.existsSync(CLAUDE_PATH)) return
  const json = readJsonSafe(CLAUDE_PATH)
  const hooks = (json.hooks as Record<string, unknown[]>) || {}
  for (const key of Object.keys(hooks)) {
    if (Array.isArray(hooks[key])) {
      hooks[key] = hooks[key].filter((item) => !JSON.stringify(item).includes(MARKER))
      if (hooks[key].length === 0) delete hooks[key]
    }
  }
  json.hooks = hooks
  writeJsonSafe(CLAUDE_PATH, json)
}

// --- 3. Cursor (~/.cursor/hooks.json) ---
const CURSOR_PATH = path.join(os.homedir(), '.cursor', 'hooks.json')

function installCursor(): void {
  ensureReporterScript()
  const json = readJsonSafe(CURSOR_PATH)
  if (!json.version) json.version = 1
  const hooks = (json.hooks as Record<string, unknown[]>) || {}

  const entries: Array<[string, string, 'cursor' | 'empty']> = [
    ['beforeSubmitPrompt', 'working', 'cursor'],
    ['stop', 'done', 'empty']
  ]

  for (const [eventName, state, fmt] of entries) {
    const existing = Array.isArray(hooks[eventName]) ? hooks[eventName] : []
    const cleaned = existing.filter((item) => !JSON.stringify(item).includes(MARKER))
    cleaned.push({ command: cmdFor('cursor', state, fmt) })
    hooks[eventName] = cleaned
  }

  json.hooks = hooks
  writeJsonSafe(CURSOR_PATH, json)
}

function uninstallCursor(): void {
  if (!fs.existsSync(CURSOR_PATH)) return
  const json = readJsonSafe(CURSOR_PATH)
  const hooks = (json.hooks as Record<string, unknown[]>) || {}
  for (const key of Object.keys(hooks)) {
    if (Array.isArray(hooks[key])) {
      hooks[key] = hooks[key].filter((item) => !JSON.stringify(item).includes(MARKER))
      if (hooks[key].length === 0) delete hooks[key]
    }
  }
  json.hooks = hooks
  writeJsonSafe(CURSOR_PATH, json)
}

// --- 4. Gemini CLI (~/.gemini/settings.json) ---
const GEMINI_PATH = path.join(os.homedir(), '.gemini', 'settings.json')

function installGemini(): void {
  ensureReporterScript()
  const json = readJsonSafe(GEMINI_PATH)
  const hooks = (json.hooks as Record<string, unknown[]>) || {}

  const entries: Array<[string, string, 'gemini' | 'empty']> = [
    ['BeforeAgent', 'working', 'gemini'],
    ['Notification', 'waiting', 'empty'],
    ['AfterAgent', 'done', 'gemini']
  ]

  for (const [eventName, state, fmt] of entries) {
    const existing = Array.isArray(hooks[eventName]) ? hooks[eventName] : []
    const cleaned = existing.filter((item) => !JSON.stringify(item).includes(MARKER))
    cleaned.push({
      matcher: '',
      hooks: [
        {
          name: `agentglow-${eventName.toLowerCase()}`,
          type: 'command',
          command: cmdFor('gemini-cli', state, fmt),
          timeout: 3000
        }
      ]
    })
    hooks[eventName] = cleaned
  }

  json.hooks = hooks
  writeJsonSafe(GEMINI_PATH, json)
}

function uninstallGemini(): void {
  if (!fs.existsSync(GEMINI_PATH)) return
  const json = readJsonSafe(GEMINI_PATH)
  const hooks = (json.hooks as Record<string, unknown[]>) || {}
  for (const key of Object.keys(hooks)) {
    if (Array.isArray(hooks[key])) {
      hooks[key] = hooks[key].filter((item) => !JSON.stringify(item).includes(MARKER))
      if (hooks[key].length === 0) delete hooks[key]
    }
  }
  json.hooks = hooks
  writeJsonSafe(GEMINI_PATH, json)
}

// --- 5. OpenAI Codex CLI (~/.codex/config.toml) ---
const CODEX_PATH = path.join(os.homedir(), '.codex', 'config.toml')
const CODEX_BEGIN = '# >>> agentglow-begin >>>'
const CODEX_END = '# <<< agentglow-end <<<'

function installCodex(): void {
  ensureReporterScript()
  fs.mkdirSync(path.dirname(CODEX_PATH), { recursive: true })
  let content = fs.existsSync(CODEX_PATH) ? fs.readFileSync(CODEX_PATH, 'utf8') : ''
  content = removeCodexBlock(content)

  let notifyLine: string
  if (process.platform === 'win32') {
    const escapedPath = WIN_REPORTER_PATH.replace(/\\/g, '\\\\')
    notifyLine = `notify = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-File", "${escapedPath}", "codex", "done", "empty"]`
  } else {
    notifyLine = `notify = ["/usr/bin/python3", "${MAC_REPORTER_PATH}", "codex", "done", "empty"]`
  }

  const block = [CODEX_BEGIN, notifyLine, CODEX_END].join('\n')
  const next = content.trim() ? `${content.trim()}\n\n${block}\n` : `${block}\n`
  fs.writeFileSync(CODEX_PATH, next, 'utf8')
}

function removeCodexBlock(content: string): string {
  const re = new RegExp(`${CODEX_BEGIN}[\\s\\S]*?${CODEX_END}\\n?`, 'g')
  return content.replace(re, '').trimEnd()
}

function uninstallCodex(): void {
  if (!fs.existsSync(CODEX_PATH)) return
  const content = fs.readFileSync(CODEX_PATH, 'utf8')
  const cleaned = removeCodexBlock(content)
  fs.writeFileSync(CODEX_PATH, cleaned ? `${cleaned}\n` : '', 'utf8')
}

// --- 6. Windsurf / Cascade (~/.codeium/windsurf/hooks.json) ---
const WINDSURF_PATH = path.join(os.homedir(), '.codeium', 'windsurf', 'hooks.json')

function installWindsurf(): void {
  ensureReporterScript()
  const json = readJsonSafe(WINDSURF_PATH)
  const hooks = (json.hooks as Record<string, unknown[]>) || {}

  const entries: Array<[string, string]> = [
    ['pre_user_prompt', 'working'],
    ['post_cascade_response', 'done']
  ]

  for (const [eventName, state] of entries) {
    const existing = Array.isArray(hooks[eventName]) ? hooks[eventName] : []
    const cleaned = existing.filter((item) => !JSON.stringify(item).includes(MARKER))
    cleaned.push({ command: cmdFor('windsurf', state, 'empty') })
    hooks[eventName] = cleaned
  }

  json.hooks = hooks
  writeJsonSafe(WINDSURF_PATH, json)
}

function uninstallWindsurf(): void {
  if (!fs.existsSync(WINDSURF_PATH)) return
  const json = readJsonSafe(WINDSURF_PATH)
  const hooks = (json.hooks as Record<string, unknown[]>) || {}
  for (const key of Object.keys(hooks)) {
    if (Array.isArray(hooks[key])) {
      hooks[key] = hooks[key].filter((item) => !JSON.stringify(item).includes(MARKER))
      if (hooks[key].length === 0) delete hooks[key]
    }
  }
  json.hooks = hooks
  writeJsonSafe(WINDSURF_PATH, json)
}

export function listAgentIntegrations(): AgentIntegrationStatus[] {
  return [
    {
      id: 'antigravity',
      name: 'Antigravity (AGY)',
      description: 'Google Antigravity 全局生命周期 Hooks（PreInvocation 运行 / Stop 完成）',
      configPath: ANTIGRAVITY_PATH,
      detected:
        fs.existsSync(path.join(os.homedir(), '.gemini', 'antigravity')) ||
        fs.existsSync(path.dirname(ANTIGRAVITY_PATH)),
      installed: containsMarker(ANTIGRAVITY_PATH),
      events: ['PreInvocation', 'Stop']
    },
    {
      id: 'claude-code',
      name: 'Claude Code',
      description: 'Anthropic 终端 Coding Agent（运行 / 等待决策 / 完成 / 报错）',
      configPath: CLAUDE_PATH,
      detected: fs.existsSync(path.dirname(CLAUDE_PATH)),
      installed: containsMarker(CLAUDE_PATH),
      events: ['UserPromptSubmit', 'Notification', 'Stop', 'PostToolUseFailure']
    },
    {
      id: 'cursor',
      name: 'Cursor',
      description: '主流 AI IDE，支持提交 Prompt 与 Agent 任务完成自动上报',
      configPath: CURSOR_PATH,
      detected: fs.existsSync(path.dirname(CURSOR_PATH)),
      installed: containsMarker(CURSOR_PATH),
      events: ['beforeSubmitPrompt', 'stop']
    },
    {
      id: 'gemini-cli',
      name: 'Gemini CLI',
      description: 'Google Gemini CLI 终端代理（BeforeAgent / Notification / AfterAgent）',
      configPath: GEMINI_PATH,
      detected: fs.existsSync(path.dirname(GEMINI_PATH)),
      installed: containsMarker(GEMINI_PATH),
      events: ['BeforeAgent', 'Notification', 'AfterAgent']
    },
    {
      id: 'codex',
      name: 'OpenAI Codex CLI',
      description: 'OpenAI 终端 Coding Agent，通过 config.toml notify 回报任务完成',
      configPath: CODEX_PATH,
      detected: fs.existsSync(path.dirname(CODEX_PATH)),
      installed: containsMarker(CODEX_PATH),
      events: ['notify (agent-turn-complete)']
    },
    {
      id: 'windsurf',
      name: 'Windsurf (Cascade)',
      description: 'Codeium AI IDE，支持 Cascade 对话开始与完成钩子',
      configPath: WINDSURF_PATH,
      detected: fs.existsSync(path.dirname(WINDSURF_PATH)),
      installed: containsMarker(WINDSURF_PATH),
      events: ['pre_user_prompt', 'post_cascade_response']
    }
  ]
}

export function installAgentIntegration(id: AgentId): AgentIntegrationStatus[] {
  switch (id) {
    case 'antigravity':
      installAntigravity()
      break
    case 'claude-code':
      installClaude()
      break
    case 'cursor':
      installCursor()
      break
    case 'gemini-cli':
      installGemini()
      break
    case 'codex':
      installCodex()
      break
    case 'windsurf':
      installWindsurf()
      break
  }
  return listAgentIntegrations()
}

export function uninstallAgentIntegration(id: AgentId): AgentIntegrationStatus[] {
  switch (id) {
    case 'antigravity':
      uninstallAntigravity()
      break
    case 'claude-code':
      uninstallClaude()
      break
    case 'cursor':
      uninstallCursor()
      break
    case 'gemini-cli':
      uninstallGemini()
      break
    case 'codex':
      uninstallCodex()
      break
    case 'windsurf':
      uninstallWindsurf()
      break
  }
  return listAgentIntegrations()
}

export function installAllDetectedIntegrations(): AgentIntegrationStatus[] {
  const all = listAgentIntegrations()
  for (const item of all) {
    if (
      item.detected ||
      item.id === 'antigravity' ||
      item.id === 'claude-code' ||
      item.id === 'cursor'
    ) {
      installAgentIntegration(item.id)
    }
  }
  return listAgentIntegrations()
}

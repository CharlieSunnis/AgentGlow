<div align="center">
  <img src="native/assets/AppIcon-1024.png" width="128" height="128" alt="AgentGlow Icon" />
  <h1>AgentGlow</h1>
  <p><strong>Native MagSafe 3 physical status light companion for AI Coding Agents on macOS</strong></p>
  <p>专为 Apple Silicon MacBook 打造的纯原生 AI Coding Agent 物理状态灯伴侣</p>
  <p>
    <a href="#english">English</a> · <a href="#中文介绍">中文介绍</a> · <a href="https://github.com/CharlieSunnis/AgentGlow/releases">Releases</a>
  </p>
</div>

---

<a id="english"></a>

## English

**AgentGlow** is a ~1 MB pure native macOS utility (Swift + SwiftUI **Liquid Glass** + IOKit SMC) that turns your Apple Silicon MacBook's **MagSafe 3 charging LED** into an ambient status light for your AI Coding Agents — paired with **Clamshell No-Sleep mode** so you can close the lid, step away from your desk, and tell at a glance whether your agent is working, waiting for your decision, finished, or errored.

### Highlights

- **Ultra-Lightweight Pure Native ARM64 (~1 MB)**: Built with Swift, SwiftUI Liquid Glass dark UI, AppKit Menu Bar, and direct IOKit SMC (`ACLC`) control — zero Electron, zero Node.js runtime.
- **Zero-Conflict MagSafe 3 Light Language**: Uses heartbeat and two-color alternation rhythms that never mimic macOS's native solid charging states or pure-amber charger fault blinks.
- **Clamshell No-Sleep Mode**: Keeps your MacBook awake with the lid closed (`pmset -a disablesleep 1` + `caffeinate`) while active, and guarantees restoration on stop or quit.
- **One-Click Mainstream Agent Integration**:
  - **Antigravity (AGY)** (`~/.gemini/config/hooks.json`)
  - **Claude Code** (`~/.claude/settings.json`)
  - **Cursor** (`~/.cursor/hooks.json`)
  - **Gemini CLI** (`~/.gemini/settings.json`)
  - **OpenAI Codex CLI** (`~/.codex/config.toml`)
  - **Windsurf (Cascade)** (`~/.codeium/windsurf/hooks.json`)
  - **Universal Local HTTP Webhook**: `curl http://127.0.0.1:4789/state/{working|waiting|done|error|idle}`

### MagSafe 3 Light Language

| Agent State | MagSafe 3 Pattern | Meaning |
| :--- | :--- | :--- |
| **`working`** | Green double-beat heartbeat | Agent is actively running (safe to close lid / step away) |
| **`waiting`** | Green triple-pulse | Waiting for your approval or input |
| **`done`** | Slow Green ↔ Amber alternation | Task finished (auto-clears after 60s or when lid opens) |
| **`error`** | Fast Amber ↔ Green alternation | Execution failed or tool errored |
| **`idle`** | Native macOS charging LED (`0x00`) | Hands control back to macOS |

### Requirements & Build

- Apple Silicon MacBook (M1 Pro/Max, M2, M3, M4 or newer) with a **MagSafe 3** charging port, running macOS 14.0+.

```bash
./native/macos/build_dmg.sh
# Output: dist-native/AgentGlow-1.0.0-mac-arm64.dmg
```

---

<a id="中文介绍"></a>

## 中文介绍

**AgentGlow** 是一款仅 **~1 MB** 的纯原生 macOS 小工具（Swift + SwiftUI **Liquid Glass 液态玻璃** + IOKit SMC）。它能接管 Apple Silicon MacBook 的 **MagSafe 3 充电线指示灯** 并配合 **合盖不休眠**，让你在合上电脑盖子或离开工位时，扫一眼充电线就能知道 AI Coding Agent 正在安心干活、等你审批、已经完成，还是发生报错。

### 核心特性

- **极致轻量纯原生 ARM64（约 1 MB）**：纯 Swift + SwiftUI 液态玻璃暗黑界面 + 顶部菜单栏常驻，无任何 Electron / Node.js 冗余依赖。
- **零冲突专属灯语**：采用双闪心跳、三连闪与绿橙交替节奏，彻底避开苹果原生的常亮充电灯与纯橙色充电器故障闪烁，界面灯珠与物理指示灯实时同频。
- **合盖不休眠 + 安全兜底恢复**：开启时自动防止合盖休眠，停止接管、退出应用或收到系统终止信号时同步恢复原生休眠策略与充电指示灯。
- **六大主流 Agent 一键无损接入**：支持 **Antigravity (AGY)**、**Claude Code**、**Cursor**、**Gemini CLI**、**OpenAI Codex CLI**、**Windsurf**，同时提供本地回环 Webhook（`http://127.0.0.1:4789/state/working`）兼容任意脚本与工具。

### MagSafe 3 灯语对照

| Agent 状态 | MagSafe 3 灯效 | 含义 |
| :--- | :--- | :--- |
| **运行中 (`working`)** | 绿色双闪心跳 | Agent 正在后台执行，可放心合盖离开 |
| **等待决策 (`waiting`)** | 绿色轻快三连闪 | 需要你开盖确认权限或做出决策 |
| **任务完成 (`done`)** | 绿 ↔ 橙 慢速交替 | 任务已完成（60 秒后或开盖自动清除提醒） |
| **异常报错 (`error`)** | 橙 ↔ 绿 快速交替 | 任务执行异常或工具报错 |
| **空闲 (`idle`)** | 归还原生充电灯 (`0x00`) | 交还系统正常显示充电电量状态 |

### 系统要求与本地构建

- 配备 **MagSafe 3** 充电接口的 Apple Silicon MacBook（M1 Pro/Max 及 M2/M3/M4 全系 Air / Pro），系统版本 macOS 14.0+。

```bash
./native/macos/build_dmg.sh
# 产物：dist-native/AgentGlow-1.0.0-mac-arm64.dmg
```

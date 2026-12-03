<div align="center">
  <img src="native/assets/AppIcon-1024.png" width="128" height="128" alt="AgentIris Icon" />
  <h1>AgentIris</h1>
  <p><strong>Ambient MagSafe 3 LED, Top-Edge Iris Glow, Battery-Safe Clamshell No-Sleep & Native iCloud Phone Push for AI Coding Agents on macOS</strong></p>
  <p>专为 Apple Silicon MacBook 打造的纯原生 AI Coding Agent 环境光眸（MagSafe 3 状态灯 · 屏幕顶边微光 · 拔电防发烫合盖不休眠 · 零软件原生手机推送）</p>
  <p>
    <a href="#english">English</a> · <a href="#中文介绍">中文介绍</a> · <a href="https://github.com/CharlieSunnis/AgentIris/releases">Releases</a>
  </p>
</div>

---

<a id="english"></a>

## English

**AgentIris** (*formerly AgentGlow* — **A**gent **I**ris = **AI**) is a ~1.7 MB pure native macOS utility (Swift + SwiftUI **Liquid Glass** + IOKit SMC + EventKit) that turns your Apple Silicon MacBook's **MagSafe 3 charging LED** (and optional **Top-Edge / Notch Iris Glow** for Type-C external monitors) into an ambient companion for your AI Coding Agents — paired with **battery-safe Clamshell No-Sleep** and **zero-extra-app native iPhone / Apple Watch push notifications via iCloud Reminders** (plus optional Bark / Feishu / WeCom / DingTalk / ntfy / Discord / Slack Webhook).

### Quick Install

```bash
# Install via Homebrew Cask (recommended)
brew install --cask charliesunnis/tap/agentiris
```

Or download the latest `AgentIris-*-mac-arm64.dmg` from [GitHub Releases](https://github.com/CharlieSunnis/AgentIris/releases).

### Highlights

- **Ultra-Lightweight Pure Native ARM64 (~1.7 MB)**: Pure Swift, SwiftUI Liquid Glass Menu Bar Popover, direct IOKit SMC (`ACLC`) control, and silent 24h GitHub Releases update badge — zero Electron, zero Node.js runtime, zero cloud backend.
- **Multi-Agent Live Monitor with Project Context & Quick Launch**: Automatically detects locally installed AI Agents, displays real macOS app icons / vector brand badges + active workspace folder name (`cwd`) + live status, and launches apps on click. Right-click the menu bar dot for instant 30-minute Snooze, Quiet Hours, Edge Glow, or Reset.
- **Zero-Conflict MagSafe 3 Light Language & Custom Blink Editor**: Uses heartbeat and two-color alternation rhythms that never mimic macOS's native solid charging states or pure-amber charger fault blinks — plus an in-popover **Custom Pattern Editor** (`0.35s – 3.00s`, up to 8 steps per state, authentic MagSafe optical fades, live hardware test, and real-time warnings against native macOS LED conflicts).
- **Top-Edge / Notch Ambient Iris Glow**: Optional click-through 2.5pt breathing glow ribbon along the top edge of every connected screen — ideal when plugged into a Type-C external monitor instead of MagSafe 3.
- **Zero-Extra-App Native iPhone & Apple Watch Push + Advanced Webhook**:
  - **Primary (iCloud Reminders)**: Native `EventKit` writes project-tagged time-sensitive alerts into a dedicated `"AgentIris"` iCloud Reminders list — **no third-party app, no backend server, no code uploaded**. Supports away/lid-closed gating, `10s / 15s / 30s` grace delay (auto-cancels on lid open / resume), Quiet Hours (`23:00 – 08:00`), and automatic cleanup.
  - **Optional Advanced Webhook**: Collapsible single-URL input with automatic protocol detection for **Bark**, **Feishu / Lark**, **WeCom**, **DingTalk**, **ntfy**, **Discord**, **Slack**, and generic JSON Webhooks.
- **Activity-Driven & Battery-Safe Clamshell No-Sleep**: Keeps your MacBook awake with the lid closed (`pmset -a disablesleep 1` + `caffeinate`) **only while a task is actively running on AC power**. Real-time `IOKit.ps` monitoring immediately restores sleep the instant you unplug MagSafe (preventing bag overheating), plus crash/force-quit self-recovery.
- **Bilingual UI (English & 简体中文)**: Follows macOS system language with live in-app switching (`System / 中文 / English`).
- **One-Click Mainstream Agent Integration**:
  - **Antigravity (AGY)** (`~/.gemini/config/hooks.json`, including `PreToolUse`/`PostToolUse` decision-prompt `waiting` hooks & `ERROR` stop mapping)
  - **Claude Code** (`~/.claude/settings.json`, including `AskUserQuestion` & permission hooks)
  - **Cursor** (`~/.cursor/hooks.json`)
  - **Gemini CLI** (`~/.gemini/settings.json`)
  - **OpenAI Codex CLI** (`~/.codex/config.toml`)
  - **Windsurf (Cascade)** (`~/.codeium/windsurf/hooks.json`)
  - **WorkBuddy Code / CodeBuddy Code CLI** (`~/.codebuddy/settings.json`) + **WorkBuddy Desktop** live log probe
  - **DeepSeek Harness** (`~/.dsh/agentiris-hooks.json` + opt-in bridge enable script)
  - **Universal Local HTTP Webhook**: `curl http://127.0.0.1:4789/state/{working|waiting|done|error|stalled|idle}?project=MyApp`

### MagSafe 3 Light Language

| Agent State | MagSafe 3 Pattern | Meaning |
| :--- | :--- | :--- |
| **`working`** | Green double-beat heartbeat | Agent is actively running (safe to close lid / step away) |
| **`waiting`** | Green triple-pulse | Waiting for your approval or decision (`ask_question` / permission) |
| **`done`** | Slow Green ↔ Amber alternation | Task finished (auto-clears on lid open or after 5 min; records "last completion") |
| **`error`** | Fast Amber ↔ Green alternation | Execution failed or tool errored (25s pulse, then falls back) |
| **`stalled`** | Amber → Green double-pulse + long pause | No heartbeat for 120s while a session is still open |
| **`idle`** | Native macOS charging LED (`0x00`) | Hands control back to macOS |

### Requirements & Build

- Apple Silicon MacBook (M1 Pro/Max, M2, M3, M4 or newer) with macOS 14.0+ (MagSafe 3 LED requires a MagSafe 3 port; Top-Edge Iris Glow & Phone Push work on all Apple Silicon Macs).

```bash
./native/macos/build_dmg.sh
# Output: dist-native/AgentIris-1.0.4-mac-arm64.dmg
```

---

<a id="中文介绍"></a>

## 中文介绍

**AgentIris**（原名 AgentGlow，首字母 **A + I = AI**，意为「Agent 环境光眸」）是一款仅 **~1.7 MB** 的纯原生 macOS 小工具（Swift + SwiftUI **Liquid Glass 液态玻璃** + IOKit SMC + EventKit）。它接管 Apple Silicon MacBook 的 **MagSafe 3 充电指示灯**，并提供 **屏幕顶边微光**（外接 Type-C 显示器适用）、**拔电安全防休眠** 以及 **零第三方软件的原生 iCloud 手机/手表推送**（同时支持折叠式 Bark / 飞书 / 企微 / 钉钉 Webhook），让你合上电脑、离开工位甚至走出房间时，依然零打扰掌控所有 AI Coding Agent 的实时动态。

### 快速安装

```bash
# 通过 Homebrew Cask 一键安装（推荐）
brew install --cask charliesunnis/tap/agentiris
```

也可以直接在 [GitHub Releases](https://github.com/CharlieSunnis/AgentIris/releases) 下载最新 `AgentIris-*-mac-arm64.dmg`。

### 核心特性

- **极致轻量纯原生 ARM64（约 1.7 MB）**：纯 Swift + SwiftUI 液态玻璃菜单栏常驻弹窗，内置静默检查新版本胶囊（每 24 小时最多检查一次，绝不弹窗打扰），无任何 Electron / Node.js 依赖与云端后端。
- **多 Agent 实时监控 + 项目目录上下文 + 右键快捷暂挂**：自动检测本机已安装 Agent，在活跃条目和手机通知中自动携带当前工作区项目目录名（如 `Antigravity · AgentIris`），点击条目即可一键快速启动；**右键菜单栏灯珠**可 1 秒暂停灯效与推送 30 分钟、切换勿扰或重置灯效。
- **零冲突专属灯语 + 自定义灯效编辑器**：采用双闪心跳、三连闪与绿橙交替节奏，彻底避开苹果原生的常亮充电灯与纯橙色充电器故障闪烁；内置「自定义灯效」面板，支持 5 种状态独立编排（1–8 拍、`0.35s – 3.00s`、贴合 MagSafe 渐隐曲线、开盖真机试灯），并实时预警原生硬件冲突。
- **屏幕顶边 / 刘海呼吸微光**：可选开启屏幕顶边 2.5pt 无点击穿透呼吸微光（支持全屏与多屏，完美同频 MagSafe 渐隐色值），适合工位使用 **Type-C 显示器一线通** 或 Mac mini / Mac Studio 的用户。
- **零第三方软件原生手机推送 + 夜间勿扰 + 进阶 Webhook**：
  - **默认零软件方案（iCloud 提醒事项）**：基于原生 `EventKit` 写入专用「AgentIris」iCloud 提醒列表，自动同步至 iPhone 锁屏与 Apple Watch 震动提醒；支持仅合盖/离开推送、`10s / 15s / 30s` 宽限延迟、开盖自动撤回清理，以及**夜间勿扰时段**（如 `23:00 – 08:00` 静默推送与闪灯，仍保持合盖运行）。
  - **可选进阶 Webhook**：折叠式单输入框自动识别 **Bark、飞书、企业微信、钉钉、ntfy、Discord、Slack** 及通用 JSON Webhook，兼顾 Android 手机与毫秒直推需求。
- **按任务触发 + 拔电即刻恢复休眠（防装包发烫）**：仅在**接通电源且有任务运行**时启用 `pmset -a disablesleep 1` + `caffeinate`；通过 `IOKit.ps` 实时监听电源切换，**拔掉充电线切电池供电的瞬间立刻恢复系统正常休眠**，杜绝合盖塞进电脑包发烫隐患，并支持崩溃/强退后重启自检恢复。
- **八种 Agent 一键接入（自动备份 + 旧版无损迁移）**：支持 **Antigravity (AGY)**（含决策提问 `PreToolUse` 等待灯效与异常终止映射）、**Claude Code**、**Cursor**、**Gemini CLI**、**OpenAI Codex CLI**、**Windsurf**、**WorkBuddy Code / 桌面版**、**DeepSeek Harness**，自动备份到 `~/.agentiris/backups/` 并平滑迁移旧版 AgentGlow 配置。

### MagSafe 3 灯语对照

| Agent 状态 | MagSafe 3 灯效 | 含义 |
| :--- | :--- | :--- |
| **运行中 (`working`)** | 绿色双闪心跳 | Agent 正在后台执行，可放心合盖离开 |
| **等待决策 (`waiting`)** | 绿色轻快三连闪 | 需要你开盖确认权限或做出决策 |
| **任务完成 (`done`)** | 绿 ↔ 橙 慢速交替 | 任务已完成（开盖自动清除，未开盖保留 5 分钟并记录「最近完成」） |
| **异常报错 (`error`)** | 橙 ↔ 绿 快速交替 | 任务执行异常或工具报错（25 秒脉冲后自动回落） |
| **疑似卡住 (`stalled`)** | 橙 → 绿 双闪 + 长停顿 | 会话 120 秒无心跳，可能已卡住（避开苹果原生纯橙故障灯） |
| **空闲 (`idle`)** | 归还原生充电灯 (`0x00`) | 交还系统正常显示充电电量状态 |

### 系统要求与本地构建

- Apple Silicon Mac（macOS 14.0+；MagSafe 3 硬件灯效需配备 MagSafe 3 接口的 MacBook，屏幕顶边微光与原生手机推送全系 Apple Silicon Mac 通用）。

```bash
./native/macos/build_dmg.sh
# 产物：dist-native/AgentIris-1.0.4-mac-arm64.dmg
```

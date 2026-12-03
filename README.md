<div align="center">
  <img src="native/assets/AppIcon-1024.png" width="128" height="128" alt="AgentIris Icon" />
  <h1>AgentIris</h1>
  <p><strong>Ambient MagSafe 3 LED, 4-Edge Screen Ambient Glow, Battery-Safe Clamshell No-Sleep & Native iCloud Phone Push for AI Coding Agents on macOS</strong></p>
  <p>专为 Apple Silicon MacBook 打造的纯原生 AI Coding Agent 环境光眸（MagSafe 3 状态灯 · 屏幕四周微光 · 拔电防发烫合盖不休眠 · 零软件原生手机推送）</p>
  <p>
    <a href="#english">English</a> · <a href="#中文介绍">中文介绍</a> · <a href="https://github.com/CharlieSunnis/AgentIris/releases">Releases</a>
  </p>
</div>

---

<a id="english"></a>

## English

**AgentIris** (*formerly AgentGlow* — **A**gent **I**ris = **AI**) is a ~1.7 MB pure native macOS utility (Swift + SwiftUI **Liquid Glass** + IOKit SMC + EventKit) that turns your Apple Silicon MacBook's **MagSafe 3 charging LED** (and optional **4-Edge / Notch Screen Ambient Glow** for Type-C external monitors) into an ambient companion for your AI Coding Agents — paired with **battery-safe Clamshell No-Sleep** and **zero-extra-app native iPhone / Apple Watch push notifications via iCloud Reminders** (plus optional Bark / Feishu / WeCom / DingTalk / ntfy / Discord / Slack Webhook).

### Quick Install

```bash
# Install via Homebrew Cask (recommended)
brew install --cask charliesunnis/tap/agentiris
```

Or download the latest `AgentIris-*-mac-arm64.dmg` from [GitHub Releases](https://github.com/CharlieSunnis/AgentIris/releases).

### Highlights

- **Ultra-Lightweight Pure Native ARM64 (~1.8 MB) with Consolidated Grouped Settings**: Pure Swift + SwiftUI Liquid Glass menu bar dashboard with four clean grouped hubs (**Lighting · Alerts · Behavior · History**), optional live menu bar styles (**Dot Only / Dot + Active Count / Dot + Live Timer**), and silent 24h GitHub Releases update badge — zero Electron, zero Node.js runtime, zero cloud backend.
- **Multi-Agent Live Monitor, Smart Project-Window Focus & Activity History**: Automatically detects locally installed AI Agents, displays real macOS app icons + active workspace folder (`cwd`) + live status, and clicking an active session or banner jumps straight to that Agent's app & matching project window. Includes a local **Activity History & Today Stats** timeline (`~/.agentiris/history.json`, latest 50 runs).
- **Zero-Conflict MagSafe 3 Light Language & Custom Blink Editor**: Uses heartbeat and two-color alternation rhythms that never mimic macOS's native solid charging states or pure-amber charger fault blinks — plus an in-popover **Custom Pattern Editor** (`0.35s – 3.00s`, up to 8 steps per state, authentic MagSafe optical fades, live hardware test, and real-time warnings against native macOS LED conflicts).
- **Pure Soft 4-Edge & MacBook Notch-Adaptive Screen Ambient Glow**: Pure-GPU feathered Gaussian light wash hugging all four screen edges and the exact MacBook notch contour (`auxiliaryTopLeftArea`/`auxiliaryTopRightArea`) with zero hard border lines. Supports `30% – 150%` intensity, **Primary vs All Displays**, **invisible in screen sharing & recordings (`sharingType = .none`)**, and optional **auto-pause in full-screen apps** (movies / presentations).
- **Unified Alerts, Native Desktop Banners, Ambient Sound & Quiet Hours**:
  - **Primary Phone Push (iCloud Reminders)**: Zero third-party phone app via native `EventKit` (`"AgentIris"` iCloud list) with away/lid-closed gating, `10s / 15s / 30s` grace delay, and auto-cleanup on lid open.
  - **Local Desktop Alerts (Open Lid)**: Optional native macOS background banners (click to focus project window) and subtle Apple-native ambient sound cues (headphone/AirPods friendly, background-only gating, adjustable volume).
  - **Optional Advanced Webhook & Quiet Mode**: Auto-detected **Bark / Feishu / WeCom / DingTalk / ntfy / Discord / Slack / JSON** Webhook, unified per-state triggers (`Waiting / Error / Stalled / Done`), configurable **Stalled Timeout** (`Off / 2m / 5m / 10m`), scheduled Quiet Hours (`23:00 – 08:00`), and 30-min Snooze.
- **Zero-Permission Global Hotkeys, `agentiris` CLI & Apple Shortcuts (`agentiris://`)**: Native Carbon hotkeys (`⌥⌘I` toggle panel, `⌥⌘R` reset LED, `⌥⌘S` toggle 30m snooze — zero Accessibility permission needed), one-click `agentiris` CLI installer (`agentiris run npm run build`, `agentiris snooze 30`), and full `agentiris://` URL scheme for Apple Shortcuts & Raycast.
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

- Apple Silicon MacBook (M1 Pro/Max, M2, M3, M4 or newer) with macOS 14.0+ (MagSafe 3 LED requires a MagSafe 3 port; 4-Edge Screen Ambient Glow & Phone Push work on all Apple Silicon Macs).

```bash
./native/macos/build_dmg.sh
# Output: dist-native/AgentIris-1.1.0-mac-arm64.dmg
```

---

<a id="中文介绍"></a>

## 中文介绍

**AgentIris**（原名 AgentGlow，首字母 **A + I = AI**，意为「Agent 环境光眸」）是一款仅 **~1.7 MB** 的纯原生 macOS 小工具（Swift + SwiftUI **Liquid Glass 液态玻璃** + IOKit SMC + EventKit）。它接管 Apple Silicon MacBook 的 **MagSafe 3 充电指示灯**，并提供 **屏幕四周柔光**（适配刘海屏与外接 Type-C 显示器）、**拔电安全防休眠** 以及 **零第三方软件的原生 iCloud 手机/手表推送**（同时支持折叠式 Bark / 飞书 / 企微 / 钉钉 Webhook），让你合上电脑、离开工位甚至走出房间时，依然零打扰掌控所有 AI Coding Agent 的实时动态。

### 快速安装

```bash
# 通过 Homebrew Cask 一键安装（推荐）
brew install --cask charliesunnis/tap/agentiris
```

也可以直接在 [GitHub Releases](https://github.com/CharlieSunnis/AgentIris/releases) 下载最新 `AgentIris-*-mac-arm64.dmg`。

### 核心特性

- **极致轻量纯原生 ARM64（约 1.8 MB）+ 同类设置分组归档**：纯 Swift + SwiftUI 液态玻璃菜单栏面板，将全部设置合并归类为四大入口（**灯光与外观 · 通知与勿扰 · 行为与联动 · 任务历史**）；支持菜单栏切换 **极简光点 / 光点+活跃数 / 光点+实时计时**，内置 24h 静默更新检测，无 Electron 与云端后端。
- **多 Agent 实时监控 + 点击直达项目窗口 + 今日任务历史**：自动检测本机已安装 Agent 并显示当前工作区项目名（`cwd`），点击活跃条目或通知横幅可直接切回对应 App 与项目窗口；本地保存最近 50 条运行耗时与今日统计（`~/.agentiris/history.json`，绝不上传云端）。
- **零冲突专属灯语 + 自定义灯效编辑器**：采用双闪心跳、三连闪与绿橙交替节奏，彻底避开苹果原生常亮充电灯与纯橙色故障闪烁；内置「自定义灯效」面板，支持 5 种状态独立编排并实时预警原生硬件冲突。
- **纯净屏幕四周柔光（适配刘海屏 · 投屏隐身 · 全屏避让）**：纯 GPU 隐形贴边高斯柔光包裹屏幕四边与 MacBook 刘海轮廓（无任何硬边细线，不遮挡桌面），支持 `30% – 150%` 强度调节、**全部屏幕 / 仅主屏**选择、**投屏/录屏自动隐身（`sharingType = .none`，会议共享不可见仅自己可见）**，以及**全屏观影/演示自动暂停**。
- **全渠道统一提醒（手机推送 + 本机后台横幅 + 环境音效 + 夜间勿扰）**：
  - **手机与手表推送**：默认基于原生 `EventKit` 写入「AgentIris」iCloud 提醒列表（免装第三方 App，支持 `10s / 15s / 30s` 宽限延迟与开盖自动清理）；同时支持折叠式 **Bark / 飞书 / 企微 / 钉钉 / ntfy / Discord / Slack** Webhook。
  - **本机后台提醒**：支持原生 macOS 后台横幅通知（点击直达现场）与 Apple 原生极简环境音效（戴耳机 / AirPods 友好、支持音量调节与仅后台触发），共用同一套状态勾选与夜间勿扰/30 分钟暂挂规则，并支持自定义 **疑似卡住阈值**（`关闭 / 2m / 5m / 10m`）。
- **免权限全局快捷键 + `agentiris` 命令行 + Apple 快捷指令联动**：原生 Carbon 全局快捷键（`⌥⌘I` 呼出面板、`⌥⌘R` 重置灯效、`⌥⌘S` 切换 30 分钟暂挂，无需辅助功能权限）；支持一键安装 `agentiris` CLI（如 `agentiris run npm run build` 自动跟随运行/完成/报错灯效）以及 `agentiris://snooze?min=30` 等 URL Scheme 自动化联动。
- **按任务触发 + 拔电即刻恢复休眠（防装包发烫）**：仅在**接通电源且有任务运行**时启用 `pmset -a disablesleep 1` + `caffeinate`；通过 `IOKit.ps` 实时监听电源切换，**拔掉充电线切电池供电的瞬间立刻恢复系统正常休眠**，杜绝合盖塞进电脑包发烫隐患，并支持崩溃/强退后重启自检恢复。
- **八种 Agent 一键接入（自动备份配置）**：支持 **Antigravity (AGY)**（含决策提问 `PreToolUse` 等待灯效与异常终止映射）、**Claude Code**、**Cursor**、**Gemini CLI**、**OpenAI Codex CLI**、**Windsurf**、**WorkBuddy Code / 桌面版**、**DeepSeek Harness**，自动备份原始配置到 `~/.agentiris/backups/`。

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

- Apple Silicon Mac（macOS 14.0+；MagSafe 3 硬件灯效需配备 MagSafe 3 接口的 MacBook，屏幕四周微光与原生手机推送全系 Apple Silicon Mac 通用）。

```bash
./native/macos/build_dmg.sh
# 产物：dist-native/AgentIris-1.1.0-mac-arm64.dmg
```

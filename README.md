<div align="center">
  <img src="native/assets/AppIcon-1024.png" width="128" height="128" alt="AgentIris Icon" />
  <h1>AgentIris</h1>
  <p><strong>Ambient MagSafe 3 LED, Clamshell No-Sleep & Native iCloud Phone Push for AI Coding Agents on macOS</strong></p>
  <p>专为 Apple Silicon MacBook 打造的纯原生 AI Coding Agent 环境光眸（MagSafe 3 状态灯 · 合盖不休眠 · 零第三方软件原生手机推送）</p>
  <p>
    <a href="#english">English</a> · <a href="#中文介绍">中文介绍</a> · <a href="https://github.com/CharlieSunnis/AgentIris/releases">Releases</a>
  </p>
</div>

---

<a id="english"></a>

## English

**AgentIris** (*formerly AgentGlow* — **A**gent **I**ris = **AI**) is a ~1.5 MB pure native macOS utility (Swift + SwiftUI **Liquid Glass** + IOKit SMC + EventKit) that turns your Apple Silicon MacBook's **MagSafe 3 charging LED** into an ambient iris for your AI Coding Agents — paired with **battery-safe Clamshell No-Sleep** and **zero-extra-app native iPhone / Apple Watch push notifications via iCloud Reminders**.

Close the lid, step away from your desk, and know at a glance — or on your wrist — whether your agent is working, waiting for your decision, finished, or errored.

### Highlights

- **Ultra-Lightweight Pure Native ARM64 (~1.5 MB)**: Built with Swift, SwiftUI Liquid Glass dark Menu Bar Popover, and direct IOKit SMC (`ACLC`) control — zero Electron, zero Node.js runtime, zero cloud backend.
- **Native Menu Bar Popover & Multi-Agent Live Monitor**: Click the menu bar LED dot to open the unified control panel — automatically detects locally installed AI Agents, displays each Agent with its real macOS app icon / vector brand badge + live activity status, and supports one-click quick launch.
- **Zero-Conflict MagSafe 3 Light Language & Custom Blink Editor**: Uses heartbeat and two-color alternation rhythms that never mimic macOS's native solid charging states or pure-amber charger fault blinks — plus an in-popover **Custom Pattern Editor** (`0.35s – 3.00s`, up to 8 steps per state, authentic MagSafe optical fades, live hardware preview, and real-time warnings against native macOS LED conflicts).
- **Zero-Extra-App Native iPhone & Apple Watch Push (iCloud Reminders)**: Uses Apple's native `EventKit` framework to write time-sensitive alerts into a dedicated `"AgentIris"` iCloud Reminders list — **no third-party app, no backend server, no code uploaded**. Includes an away/lid-closed trigger gate, configurable `10s / 15s / 30s` grace delay (auto-cancels if you return in time), and automatic cleanup on lid open.
- **Activity-Driven & Battery-Safe Clamshell No-Sleep**: Keeps your MacBook awake with the lid closed (`pmset -a disablesleep 1` + `caffeinate`) **only while a task is actively running on AC power**. Uses real-time `IOKit.ps` power-source notifications to **immediately restore sleep the instant you unplug MagSafe** (preventing overheating in a backpack), plus crash/force-quit self-recovery.
- **Bilingual UI (English & 简体中文)**: Automatically follows macOS system language with instant in-app switching (`System / 中文 / English`).
- **One-Click Mainstream Agent Integration**:
  - **Antigravity (AGY)** (`~/.gemini/config/hooks.json`, including `PreToolUse`/`PostToolUse` decision-prompt `waiting` hooks)
  - **Claude Code** (`~/.claude/settings.json`, including `AskUserQuestion` & permission hooks)
  - **Cursor** (`~/.cursor/hooks.json`)
  - **Gemini CLI** (`~/.gemini/settings.json`)
  - **OpenAI Codex CLI** (`~/.codex/config.toml`)
  - **Windsurf (Cascade)** (`~/.codeium/windsurf/hooks.json`)
  - **WorkBuddy Code / CodeBuddy Code CLI** (`~/.codebuddy/settings.json`) + **WorkBuddy Desktop** live log probe
  - **DeepSeek Harness** (`~/.dsh/agentiris-hooks.json` + opt-in bridge enable script)
  - **Universal Local HTTP Webhook**: `curl http://127.0.0.1:4789/state/{working|waiting|done|error|stalled|idle}`
  - Config edits are **backed up** to `~/.agentiris/backups/`; an unreadable/invalid config aborts the install instead of overwriting it.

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

- Apple Silicon MacBook (M1 Pro/Max, M2, M3, M4 or newer) with a **MagSafe 3** charging port, running macOS 14.0+.

```bash
./native/macos/build_dmg.sh
# Output: dist-native/AgentIris-1.0.3-mac-arm64.dmg
```

---

<a id="中文介绍"></a>

## 中文介绍

**AgentIris**（原名 AgentGlow，首字母 **A + I = AI**，意为「Agent 环境光眸」）是一款仅 **~1.5 MB** 的纯原生 macOS 小工具（Swift + SwiftUI **Liquid Glass 液态玻璃** + IOKit SMC + EventKit）。它接管 Apple Silicon MacBook 的 **MagSafe 3 充电指示灯**，结合 **拔电安全防休眠** 与 **零第三方软件的原生 iCloud 手机/手表推送**，让你合上电脑、离开工位甚至走出房间时，依然零打扰掌控所有 AI Coding Agent 的实时动态。

### 核心特性

- **极致轻量纯原生 ARM64（约 1.5 MB）**：纯 Swift + SwiftUI 液态玻璃菜单栏常驻弹窗，无任何 Electron / Node.js 冗余依赖，零云端后端。
- **菜单栏一体化控制面板 + 多 Agent 实时监控**：点击顶部菜单栏灯珠即弹出完整界面，自动检测本机已安装的 AI Agent，以「原生图标 / 矢量品牌图标 + 名称 + 实时文字状态」展示，点击条目即可一键快速启动对应应用。
- **零冲突专属灯语 + 自定义灯效编辑器**：采用双闪心跳、三连闪与绿橙交替节奏，彻底避开苹果原生的常亮充电灯与纯橙色充电器故障闪烁；内置「自定义灯效」面板，支持 5 种状态独立编排（1–8 拍、`0.35s – 3.00s`、贴合 MagSafe 渐隐曲线、开盖真机试灯），并实时预警可能与原生灯语冲突的组合。
- **零第三方软件的原生手机推送（iCloud 提醒事项）**：基于苹果原生 `EventKit` 写入专用「AgentIris」iCloud 提醒列表，**手机和 Mac 均无需安装任何第三方 App**，自动同步至 iPhone 锁屏与 Apple Watch 震动提醒；默认仅在合盖或键鼠闲置离开时触发，支持 `10s / 15s / 30s` 宽限延迟，开盖处理后自动撤回并清理旧条目。
- **按任务触发 + 拔电即刻恢复休眠（防装包发烫）**：仅在**接通电源且有任务运行**时启用 `pmset -a disablesleep 1` + `caffeinate`；通过 `IOKit.ps` 实时监听电源切换，**拔掉充电线切电池供电的瞬间立刻恢复系统正常休眠**，彻底杜绝合盖塞进电脑包发烫的隐患，并支持崩溃/强退后重启自检恢复。
- **中 / 英双语原生适配**：默认跟随 macOS 系统语言，并支持在面板设置中一键实时切换（`跟随系统 / 中文 / English`）。
- **八种 Agent 一键接入（带备份、解析失败即中止）**：支持 **Antigravity (AGY)**（含决策提问 `PreToolUse` 等待灯效与异常终止映射）、**Claude Code**、**Cursor**、**Gemini CLI**、**OpenAI Codex CLI**、**Windsurf**、**WorkBuddy Code / 桌面版**、**DeepSeek Harness**，只接入检测到的工具；修改前自动备份到 `~/.agentiris/backups/`，并自动平滑迁移旧版 AgentGlow 配置。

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

- 配备 **MagSafe 3** 充电接口的 Apple Silicon MacBook（M1 Pro/Max 及 M2/M3/M4 全系 Air / Pro），系统版本 macOS 14.0+。

```bash
./native/macos/build_dmg.sh
# 产物：dist-native/AgentIris-1.0.3-mac-arm64.dmg
```

### 状态保真与本地接口

- **优先级抢占**：多个 Agent 状态合并为同一盏灯，按 `waiting（绿色三连闪） > error（橙绿快交替） > stalled（橙绿双闪+长停顿） > working（绿色双闪心跳） > done（绿橙慢交替） > idle` 优先级显示。
- **窗口与状态栏同频**：窗口主灯珠、顶部菜单栏图标与物理 MagSafe 3 指示灯严格同频，均采用两段式渐隐换色（先淡出至暗、再切色淡入）。
- **本地 HTTP 接口（仅 `127.0.0.1:4789`）**：
  - 只读：`GET /status`、`GET /sessions`
  - 写入：`GET|POST /state/<state>?agent=&session=&detail=&preview=1`（`preview=1` 可在开盖时预览物理灯效）、`POST /hook`、`POST /reset`
  - 安全：拦截非本机 `Origin` / 跨站请求（返回 403），超大请求返回 413。
- **WorkBuddy 桌面版支持**：若检测到 `~/.workbuddy`，会在后台监听会话日志写入活动并定时发送心跳，无写入约 20 秒后转为 `done`（可在设置中关闭）。CLI 版直接走 `~/.codebuddy/settings.json` 官方 hooks。
- **DeepSeek Harness 支持**：通过 `@deepseek-ai/dsh-hooks-claude-code` 桥接，接入后生成 `~/.agentiris/enable-dsh.sh` 供手动一键启用，不自动改动 `cordis.patch.yml`。

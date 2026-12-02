<div align="center">
  <img src="native/assets/AppIcon-1024.png" width="128" height="128" alt="AgentGlow Icon" />
  <h1>AgentGlow</h1>
  <p><strong>Native, ultra-lightweight physical status light companion for AI Coding Agents</strong></p>
  <p>纯原生、超轻量的 AI Coding Agent 物理光源状态伴侣</p>
  <p>
    <a href="#english">English</a> · <a href="#中文介绍">中文介绍</a> · <a href="https://github.com/CharlieSunnis/AgentGlow/releases">Releases</a>
  </p>
</div>

---

<a id="english"></a>

## English

**AgentGlow** takes over your computer's built-in hardware lighting to ambiently reflect the live running state of your AI Coding Agents — so you can close your MacBook lid or step away from your desk and still tell at a glance whether your agent is working, waiting for your decision, finished, or errored.

### Platform Support

- **✅ macOS Native (Apple Silicon / ARM64 · ~1 MB · Hardware Verified)**
  - Pure Swift + SwiftUI (**macOS Liquid Glass** dark theme) + IOKit SMC (`ACLC`) driver — zero Electron, zero Node.js runtime.
  - Controls the **MagSafe 3 charging LED** with a **zero-conflict light language** designed to never mimic native charging or charger-fault blink states.
  - **Clamshell No-Sleep mode**: disables lid-closed sleep (`pmset -a disablesleep 1` + `caffeinate -s`) while active, and automatically restores sleep & native charging LED when stopped or quit.
  - Native Menu Bar icon, Launch at Login (`SMAppService`), and 1:1 hardware-synced optical LED preview.
  - *Verified on MacBook Air (M3, MagSafe 3).*

- **⚠️ Windows 11 Native (x64 · Experimental / Untested on Real Hardware)**
  - Pure C# .NET 8 WPF + in-process WinRT `Windows.Devices.Lights.LampArray` (**Windows 11 Dynamic Lighting**).
  - Drives compatible keyboards, mice, chassis RGB, and LED strips with **3D spatial wave effects** and **customizable 3-group priority ordering** (*Peripherals / Chassis / Custom*).
  - Built and packaged via GitHub Actions `windows-latest`, **not yet tested on a physical Windows 11 machine**. Feedback and Issues are welcome!

### Supported AI Coding Agents (One-Click Hook Setup)

- **Antigravity (AGY)** (`~/.gemini/config/hooks.json`)
- **Claude Code** (`~/.claude/settings.json`)
- **Cursor** (`~/.cursor/hooks.json`)
- **Gemini CLI** (`~/.gemini/settings.json`)
- **OpenAI Codex CLI** (`~/.codex/config.toml`)
- **Windsurf (Cascade)** (`~/.codeium/windsurf/hooks.json`)
- **Universal Local HTTP Webhook**: `http://127.0.0.1:4789/state/{working|waiting|done|error|idle}` (works with OpenCode, Cline, Aider, or any CLI script)

### Light Language

| Agent State | macOS MagSafe 3 (Zero-Conflict) | Windows 11 Dynamic Lighting (Spatial Wave) |
| :--- | :--- | :--- |
| **`working`** | Green double-beat heartbeat | Center-out expanding wave *(safe to step away)* |
| **`waiting`** | Green triple-pulse | 3× rapid edge-to-center convergence *(decision needed)* |
| **`done`** | Slow Green ↔ Amber alternation | Smooth edge-to-center convergence *(ready to review)* |
| **`error`** | Fast Amber ↔ Green alternation | Alternating shrink & expand red-orange alert |
| **`idle`** | Restores native macOS charging LED | Releases `LampArray` handles, restores Windows lighting |

### Build from Source

```bash
# macOS (Apple Silicon / ARM64)
./native/macos/build_dmg.sh
# Output: dist-native/AgentGlow-1.0.0-mac-arm64.dmg
```

```powershell
# Windows 11 (x64 self-contained single-file EXE)
dotnet publish native/windows/AgentGlow.Windows.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o dist-native/win
```

---

<a id="中文介绍"></a>

## 中文介绍

**AgentGlow** 是一款纯原生、超轻量的 AI Coding Agent 物理光源状态伴侣。当你把耗时任务交给 AI Agent 运行、合上 MacBook 盖子或起身离开工位时，只需用余光扫一眼充电线或键盘灯效，就能立刻知道 Agent 正在安心干活、卡住等你决策、已经完成，还是发生报错。

### 平台支持与测试状态

- **✅ macOS 原生版（Apple Silicon / ARM64 · 约 1 MB · 已真机实测通过）**
  - 纯 Swift + SwiftUI（**Apple Liquid Glass 液态玻璃暗黑主题**）+ IOKit SMC (`ACLC`) 驱动，无 Electron / Node.js 冗余体积。
  - **MagSafe 3 零冲突专属灯语**：避开原生常亮充电灯与纯橙色充电故障闪，物理指示灯与界面光学预览严格同频同步。
  - **合盖防休眠**：开启接管时自动关闭合盖休眠（`pmset -a disablesleep 1` + `caffeinate -s`），合盖后 Agent 不断网继续后台运行；停止或完全退出时同步恢复系统休眠与原生充电灯。
  - 支持顶部菜单栏常驻、一键免密授权、开机静默自启，以及开盖自动清除已完成提醒。
  - *实测设备：MacBook Air (M3, MagSafe 3)。*

- **⚠️ Windows 11 原生版（x64 · Experimental / 未经真机测试）**
  - 纯 C# .NET 8 WPF + 进程内直驱 WinRT `Windows.Devices.Lights.LampArray`（**Win11 原生动态光效**）。
  - 支持兼容键盘、鼠标、机箱与灯带的 **三维空间波纹动效**，以及 **外设灯源 / 主机光源 / 自定义灯源** 三大分组的自定义优先级排序。
  - 已通过 GitHub Actions `windows-latest` 自动编译打包，但**由于作者目前缺少 Windows 11 实机，尚未经过真机验证**，欢迎 Win11 用户体验并提交 Issue 反馈！

### 主流 Agent 一键接入

内置零阻塞原生上报器（macOS 使用 `/usr/bin/python3`，Windows 使用内置 PowerShell，不依赖 Node PATH）：
- **Antigravity (AGY)**、`Claude Code`、`Cursor`、`Gemini CLI`、`OpenAI Codex CLI`、`Windsurf (Cascade)`
- 通用本地 HTTP 接口：`curl http://127.0.0.1:4789/state/working`（兼容 OpenCode、Cline、Aider 或任意构建脚本）

### 双端灯语设计

| Agent 状态 | macOS MagSafe 3（零冲突灯语） | Windows 11 动态光效（空间语义波纹） |
| :--- | :--- | :--- |
| **运行中 (`working`)** | 绿色双闪心跳 | 中点扩散光效（示意可安心离开） |
| **等待决策 (`waiting`)** | 绿色轻快三连闪 | 快速收缩三次到中点（示意快速决策） |
| **任务完成 (`done`)** | 绿 ↔ 橙 慢速交替 | 周围收缩至中点（示意靠近验收） |
| **异常报错 (`error`)** | 橙 ↔ 绿 快速交替 | 收缩 + 扩散交替波（红橙警报） |
| **空闲 (`idle`)** | 归还系统默认充电灯 | 释放句柄，归还 Win11 系统默认灯效 |

### 目录结构

```text
native/
├── assets/          # 矢量主图标 (AppIcon-1024.png)
├── macos/           # macOS 纯原生 SwiftUI + AppKit + IOKit SMC Helper
└── windows/         # Windows 11 纯原生 C# WPF + WinRT LampArray
.github/workflows/   # 双端原生自动构建与发布流水线
```

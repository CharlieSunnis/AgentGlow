# AgentGlow

**AgentGlow** 是一款原生、轻量的 AI Coding Agent 物理光源状态伴侣，接管电脑原生光源实时反馈 Agent 运行状态：

- **macOS 原生版（ARM64 · SwiftUI Liquid Glass · ~1 MB · ✅ 已真机实测）**：接管 Apple Silicon MacBook 的 **MagSafe 3 充电线指示灯** + **合盖防休眠**，合上盖子离开工位也能一眼感知 Agent 进度。
- **Windows 11 原生版（C# WPF · WinRT `LampArray` · ⚠️ Experimental / 未经真机测试）**：进程内直驱 **Win11 动态光效**（键盘、鼠标、机箱、灯带），支持 **外设 / 主机 / 自定义三大光源优先级排序** 与空间波纹动效。目前已完成云端编译打包但尚未在实机验证，欢迎 Windows 11 用户测试反馈。
- **全主流 Agent 一键接入**：Antigravity (AGY)、Claude Code、Cursor、Gemini CLI、OpenAI Codex CLI、Windsurf，以及通用本地 HTTP Webhook (`127.0.0.1:4789`)。

## 双端灯语设计

| Agent 状态 | macOS MagSafe 3（零冲突灯语） | Windows 11 动态光效（空间语义波纹） |
| :--- | :--- | :--- |
| **运行中 (`working`)** | 绿色双闪心跳 | 中点扩散光效（示意可安心离开） |
| **等待决策 (`waiting`)** | 绿色轻快三连闪 | 快速收缩三次到中点（示意快速决策） |
| **任务完成 (`done`)** | 绿 ↔ 橙 慢速交替 | 周围收缩至中点（示意靠近验收） |
| **异常报错 (`error`)** | 橙 ↔ 绿 快速交替 | 收缩 + 扩散交替波（红橙警报） |
| **空闲 (`idle`)** | 归还系统默认充电灯 | 释放句柄，归还 Win11 系统默认灯效 |

## 本地构建

### macOS (Apple Silicon / ARM64)
```bash
./native/macos/build_dmg.sh
# 产物：dist-native/AgentGlow-1.0.0-mac-arm64.dmg
```

### Windows 11 (x64 单文件免依赖)
```powershell
dotnet publish native/windows/AgentGlow.Windows.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o dist-native/win
```

## 目录结构

```text
native/
├── assets/          # 矢量主图标 (AppIcon-1024.png)
├── macos/           # macOS 纯原生 SwiftUI + AppKit + IOKit SMC Helper
└── windows/         # Windows 11 纯原生 C# WPF + WinRT LampArray
.github/workflows/   # 双端自动构建与发布流水线
```

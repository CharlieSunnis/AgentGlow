# Vibe Desktop Studio (Win + Mac 跨平台桌面开发平台)

在 Mac 上用 AI 快速 Vibe Coding，一套代码同时产出 **macOS (.dmg)** 与 **Windows (.exe)** 原生桌面应用。

## 技术栈

- **桌面容器**: Electron 36 + `electron-vite` (热重载 + 极速构建)
- **前端界面**: React 19 + TypeScript + Tailwind CSS v4 + `lucide-react`
- **双端打包**: `electron-builder` (支持 macOS Apple Silicon/Intel `.dmg` & Windows NSIS/Portable `.exe`)
- **云端发布**: GitHub Actions 自动双端编译并上传 GitHub Releases

## 快速开始

```bash
# 1. 启动本地热重载开发窗口（改代码实时刷新）
pnpm dev

# 2. 类型检查
pnpm typecheck

# 3. 本地打包 macOS 安装包（输出在 dist/ 目录）
pnpm dist:mac

# 4. 本地打包 Windows 安装包（输出在 dist/ 目录）
pnpm dist:win
```

## 云端自动构建 Windows & macOS 双端安装包

将代码推送到你的 GitHub 仓库后，有两种方式触发双端自动打包：

1. **推送版本标签（自动创建 GitHub Release 并附带 Win + Mac 安装包）**：
   ```bash
   ./scripts/release.sh 0.1.1
   ```
   或手动执行：
   ```bash
   git tag v0.1.1
   git push origin main --tags
   ```
2. **在 GitHub 网页手动触发**：
   进入仓库的 **Actions** -> **Build & Release (Win + Mac)** -> 点击 **Run workflow**，构建完成后直接在 Artifacts 下载 `.exe` 和 `.dmg`。

## 开始 Vibe Coding

直接对你的 AI 助手说你想做什么软件即可，例如：
> "帮我把这个应用改造成一个本地 Markdown 剪贴板管理器，支持快捷键唤起、标签分类和导出文件"

仓库内置了 `AGENTS.md`，AI 会自动遵守 Electron 主进程/渲染进程安全 IPC 规范以及 Win/Mac 跨平台最佳实践。

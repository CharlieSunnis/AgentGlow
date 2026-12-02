# AGENTS.md — Vibe Coding 跨平台桌面应用开发规范 (Win + Mac)

本仓库是基于 **Electron + electron-vite + React 19 + TypeScript + Tailwind CSS v4** 的跨平台桌面软件开发底座，专为在 macOS 上通过 AI 高效 Vibe Coding 并同时交付 **Windows (.exe)** 和 **macOS (.dmg)** 而设计。

## 1. 目录职责边界

- `src/main/index.ts` — Electron 主进程：窗口管理、系统能力（文件读写、系统托盘、原生对话框、Shell 调用）及 `ipcMain.handle(...)` 注册。
- `src/preload/index.ts` & `src/preload/index.d.ts` — 安全 IPC 桥接层：通过 `contextBridge.exposeInMainWorld('api', ...)` 暴露强类型方法。**严禁关闭 `contextIsolation`**，严禁在渲染进程直接 `require('fs')` 或导入 Node 模块。
- `src/renderer/src/` — 前端界面层（React + Tailwind v4）：
  - `components/ui/` — 可复用的基础 UI 组件（Button、Card、Badge 等），新增通用控件优先放在此处。
  - `lib/cn.ts` — Tailwind 类名合并工具 `cn(...)`。
  - `App.tsx` — 应用主入口。
- `electron-builder.yml` — Windows & macOS 打包配置（修改应用名称 `productName` 和 `appId` 时同步更新此处）。
- `.github/workflows/release.yml` — 云端自动构建 Windows & macOS 安装包并发布到 GitHub Releases。

## 2. 新增系统级能力（IPC）的标准三步法

当需要读写本地文件、调用系统 API 或执行本地命令时，严格按以下 3 步实现：
1. 在 `src/main/index.ts` 的 `registerIpcHandlers()` 中注册 `ipcMain.handle('domain:action', ...)`。
2. 在 `src/preload/index.ts` 中添加对应的 `ipcRenderer.invoke('domain:action', ...)` 封装，并在 `src/preload/index.d.ts` 中补充 TypeScript 类型定义。
3. 在 `src/renderer/src/` 中通过 `window.api.<method>()` 调用。

## 3. Windows & macOS 跨平台开发铁律

- **路径拼接**：永远使用 `path.join(...)` 或 `app.getPath('userData')`，禁止硬编码 `/` 或 `\\` 路径，禁止写入应用安装目录。
- **窗口顶部栏**：macOS 使用 `hiddenInset` 红绿灯，顶部拖拽区域需加 `app-drag` 类名，可交互按钮加 `app-no-drag`，且在 `platform === 'darwin'` 时左侧预留 `pl-20` 空间避免遮挡红绿灯。
- **快捷键**：使用 Electron 的 `CommandOrControl+...` 兼容 macOS (`Cmd`) 和 Windows (`Ctrl`)。
- **依赖选择**：尽量使用纯 JS/TS 依赖，避免引入需要 C++ 原生编译（`node-gyp`）的包，以确保 Mac/Win 双端打包零故障。

## 4. 常用验证命令

每次完成功能开发后，必须运行以下命令确认无报错：
- `pnpm typecheck` — 检查主进程与渲染进程全部 TypeScript 类型
- `pnpm build` — 验证生产构建是否通过
- `pnpm dev` — 启动本地热重载窗口预览
- `pnpm dist:mac` — 本地打包 macOS `.dmg` 与 `.zip`

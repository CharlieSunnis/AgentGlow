import { app, BrowserWindow, ipcMain, shell } from 'electron'
import { join } from 'path'
import { electronApp, is, optimizer } from '@electron-toolkit/utils'
import os from 'os'
import { AgentLightState, AgentStateEngine } from './stateEngine'
import { LocalHookServer } from './httpServer'
import { HardwareController } from './hardwareController'
import { AppSettings, SettingsStore } from './settingsStore'
import { TrayManager } from './trayManager'
import {
  AgentId,
  installAgentIntegration,
  installAllDetectedIntegrations,
  listAgentIntegrations,
  uninstallAgentIntegration
} from './agentIntegrations'

const stateEngine = new AgentStateEngine()
const hookServer = new LocalHookServer(stateEngine, 4789)
const hardware = new HardwareController()

let settingsStore: SettingsStore
let trayManager: TrayManager
let mainWindow: BrowserWindow | null = null
let isQuitting = false

function buildSnapshot() {
  const hw = hardware.getStatus()
  const settings = settingsStore.get()
  return {
    effectiveState: stateEngine.getEffectiveState(),
    sessions: stateEngine.getSessions(),
    logs: stateEngine.getLogs(),
    lidClosed: hw.lidClosed,
    hardwareActive: hw.hardwareActive,
    lidOnly: settings.lidOnly,
    preventClamshellSleep: settings.preventClamshellSleep,
    autoStart: settings.autoStart,
    autoActivateOnLaunch: settings.autoActivateOnLaunch,
    minimizeToTray: settings.minimizeToTray,
    devicePriority: settings.devicePriority,
    enabledGroups: settings.enabledGroups,
    applyAllEnabled: settings.applyAllEnabled,
    hasMacPrivilege: hw.hasMacPrivilege,
    sleepDisabledActual: hw.sleepDisabledActual,
    winDevices: hw.winDevices,
    winSidecarAvailable: hw.winSidecarAvailable,
    serverPort: hookServer.port,
    platform: process.platform
  }
}

function syncTrayAndRenderer(): void {
  const snap = buildSnapshot()
  trayManager?.update({
    state: snap.effectiveState,
    hardwareActive: snap.hardwareActive,
    autoStart: snap.autoStart
  })
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('glow:snapshot', snap)
  }
}

function applyAutoStart(enabled: boolean): void {
  try {
    app.setLoginItemSettings({
      openAtLogin: enabled,
      openAsHidden: true,
      args: ['--hidden']
    })
  } catch (err) {
    console.error('[AutoStart] Failed to update login item:', err)
  }
}

function showMainWindow(): void {
  if (!mainWindow || mainWindow.isDestroyed()) {
    createWindow(false)
    return
  }
  if (mainWindow.isMinimized()) mainWindow.restore()
  mainWindow.show()
  mainWindow.focus()
}

function createWindow(startHidden = false): void {
  const isMac = process.platform === 'darwin'

  mainWindow = new BrowserWindow({
    width: 1180,
    height: 840,
    minWidth: 920,
    minHeight: 660,
    show: false,
    autoHideMenuBar: true,
    ...(isMac
      ? {
          titleBarStyle: 'hiddenInset',
          trafficLightPosition: { x: 16, y: 16 }
        }
      : {}),
    webPreferences: {
      preload: join(__dirname, '../preload/index.js'),
      sandbox: false,
      contextIsolation: true
    }
  })

  mainWindow.on('ready-to-show', () => {
    if (!startHidden) {
      mainWindow?.show()
    }
  })

  mainWindow.on('close', (event) => {
    if (!isQuitting && settingsStore.get().minimizeToTray) {
      event.preventDefault()
      mainWindow?.hide()
    }
  })

  mainWindow.on('closed', () => {
    mainWindow = null
  })

  mainWindow.webContents.setWindowOpenHandler((details) => {
    shell.openExternal(details.url)
    return { action: 'deny' }
  })

  if (is.dev && process.env['ELECTRON_RENDERER_URL']) {
    mainWindow.loadURL(process.env['ELECTRON_RENDERER_URL'])
  } else {
    mainWindow.loadFile(join(__dirname, '../renderer/index.html'))
  }
}

function registerIpcHandlers(): void {
  ipcMain.handle('app:getSystemInfo', () => ({
    appName: app.getName(),
    appVersion: app.getVersion(),
    platform: process.platform,
    arch: process.arch,
    osRelease: os.release(),
    electron: process.versions.electron,
    chrome: process.versions.chrome,
    node: process.versions.node
  }))

  ipcMain.handle('app:openExternal', async (_event, url: string) => {
    if (url.startsWith('https://') || url.startsWith('http://')) {
      await shell.openExternal(url)
    }
  })

  ipcMain.handle('glow:getSnapshot', () => buildSnapshot())

  ipcMain.handle('glow:setHardwareActive', (_event, active: boolean) => {
    if (active) {
      hardware.start()
    } else {
      hardware.stop()
    }
    syncTrayAndRenderer()
    return buildSnapshot()
  })

  ipcMain.handle('glow:setOptions', (_event, patch: Partial<AppSettings>) => {
    const next = settingsStore.update(patch)
    if (typeof patch.autoStart === 'boolean') {
      applyAutoStart(patch.autoStart)
    }
    hardware.setOptions({
      lidOnly: next.lidOnly,
      preventClamshellSleep: next.preventClamshellSleep,
      devicePriority: next.devicePriority,
      enabledGroups: next.enabledGroups,
      applyAllEnabled: next.applyAllEnabled
    })
    syncTrayAndRenderer()
    return buildSnapshot()
  })

  ipcMain.handle('glow:setupMacPrivilege', async () => {
    const res = await hardware.setupMacPrivilege()
    syncTrayAndRenderer()
    return res
  })

  ipcMain.handle('glow:openWinLightingSettings', async () => {
    if (process.platform === 'win32') {
      await shell.openExternal('ms-settings:personalization-lighting')
      return { ok: true }
    }
    return { ok: false }
  })

  ipcMain.handle('glow:triggerState', (_event, state: AgentLightState, agent = 'manual') => {
    if (agent === 'manual') {
      hardware.setForcePreview(state !== 'idle')
      if (!hardware.getStatus().hardwareActive && state !== 'idle') {
        hardware.start()
      }
    }
    stateEngine.report(agent, state, 'ui-test', '控制台手动试灯')
    syncTrayAndRenderer()
    return buildSnapshot()
  })

  ipcMain.handle('glow:resetStates', () => {
    hardware.setForcePreview(false)
    stateEngine.clearAll()
    syncTrayAndRenderer()
    return buildSnapshot()
  })

  ipcMain.handle('glow:listAgents', () => listAgentIntegrations())
  ipcMain.handle('glow:installAgent', (_event, id: AgentId) => installAgentIntegration(id))
  ipcMain.handle('glow:uninstallAgent', (_event, id: AgentId) => uninstallAgentIntegration(id))
  ipcMain.handle('glow:installAllAgents', () => installAllDetectedIntegrations())
}

// Ensure single instance so background tray daemon never duplicates
const gotLock = app.requestSingleInstanceLock()
if (!gotLock) {
  app.quit()
} else {
  app.on('second-instance', () => {
    showMainWindow()
  })

  app.whenReady().then(async () => {
    electronApp.setAppUserModelId('com.vibe.desktop.studio')
    settingsStore = new SettingsStore()
    const saved = settingsStore.get()

    hardware.setOptions({
      lidOnly: saved.lidOnly,
      preventClamshellSleep: saved.preventClamshellSleep,
      devicePriority: saved.devicePriority,
      enabledGroups: saved.enabledGroups,
      applyAllEnabled: saved.applyAllEnabled
    })

    trayManager = new TrayManager({
      onShowWindow: () => showMainWindow(),
      onToggleHardware: () => {
        if (hardware.getStatus().hardwareActive) hardware.stop()
        else hardware.start()
        syncTrayAndRenderer()
      },
      onToggleAutoStart: () => {
        const nextVal = !settingsStore.get().autoStart
        settingsStore.update({ autoStart: nextVal })
        applyAutoStart(nextVal)
        syncTrayAndRenderer()
      },
      onResetState: () => {
        stateEngine.clearAll()
        syncTrayAndRenderer()
      },
      onQuit: () => {
        isQuitting = true
        app.quit()
      }
    })
    trayManager.init()

    app.on('browser-window-created', (_, window) => {
      optimizer.watchWindowShortcuts(window)
    })

    stateEngine.onChange((effectiveState) => {
      const hasManual = stateEngine.getSessions().some((s) => s.agent === 'manual')
      hardware.setForcePreview(hasManual)
      hardware.setState(effectiveState)
      syncTrayAndRenderer()
    })

    hardware.onLidChange((closed) => {
      if (!closed) {
        stateEngine.clearDoneSessions()
      }
      syncTrayAndRenderer()
    })

    hardware.onStatusChange(() => {
      syncTrayAndRenderer()
    })

    try {
      await hookServer.start()
    } catch (err) {
      console.error('Failed to start local hook server:', err)
    }

    // Auto-activate lighting engine on launch when configured (turnkey UX)
    if (saved.autoActivateOnLaunch) {
      hardware.start()
    }

    registerIpcHandlers()
    const launchedHidden =
      process.argv.includes('--hidden') ||
      (process.platform === 'darwin' && app.getLoginItemSettings().wasOpenedAsHidden)
    createWindow(launchedHidden)
    syncTrayAndRenderer()

    app.on('activate', () => {
      showMainWindow()
    })
  })

  app.on('before-quit', () => {
    isQuitting = true
    hardware.stop()
    hookServer.stop()
    trayManager?.destroy()
  })

  app.on('window-all-closed', () => {
    // Keep running in system tray unless user explicitly quits
    if (isQuitting && process.platform !== 'darwin') {
      app.quit()
    }
  })
}

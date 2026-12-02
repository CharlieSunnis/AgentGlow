import { app, Menu, nativeImage, Tray } from 'electron'
import { AgentLightState } from './stateEngine'

const IS_MAC = process.platform === 'darwin'

const STATE_LABELS: Record<AgentLightState, string> = IS_MAC
  ? {
      idle: '空闲 (原生充电灯)',
      working: '运行中 (绿双闪心跳)',
      waiting: '等待决策 (绿三连闪)',
      done: '任务完成 (绿橙慢替)',
      error: '异常报错 (橙绿快替)'
    }
  : {
      idle: '空闲 (系统默认灯效)',
      working: '运行中 (中点扩散)',
      waiting: '等待决策 (三连快缩)',
      done: '任务完成 (周围收缩)',
      error: '异常报错 (缩扩警报)'
    }

function createTrayIcon(colorHex: string): Electron.NativeImage {
  // Crisp 18x18 SVG circle icon rendered as data URL (zero external asset issues on Win & Mac)
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 18 18"><circle cx="9" cy="9" r="6" fill="${colorHex}" stroke="#ffffff" stroke-opacity="0.35" stroke-width="1.5"/></svg>`
  const url = `data:image/svg+xml;base64,${Buffer.from(svg).toString('base64')}`
  const img = nativeImage.createFromDataURL(url)
  return img.resize({ width: 16, height: 16 })
}

const STATE_COLORS: Record<AgentLightState, string> = {
  idle: '#71717a',
  working: '#10b981',
  waiting: '#f59e0b',
  done: '#34d399',
  error: '#ef4444'
}

export interface TrayCallbacks {
  onShowWindow: () => void
  onToggleHardware: () => void
  onToggleAutoStart: () => void
  onResetState: () => void
  onQuit: () => void
}

export class TrayManager {
  private tray: Tray | null = null
  private state: AgentLightState = 'idle'
  private hardwareActive = false
  private autoStart = false

  constructor(private callbacks: TrayCallbacks) {}

  public init(): void {
    if (this.tray) return
    this.tray = new Tray(createTrayIcon(STATE_COLORS.idle))
    this.tray.setToolTip('AgentGlow — Coding Agent 光源助手')
    this.tray.on('click', () => {
      if (process.platform !== 'darwin') {
        this.callbacks.onShowWindow()
      }
    })
    this.tray.on('double-click', () => this.callbacks.onShowWindow())
    this.refreshMenu()
  }

  public update(params: {
    state?: AgentLightState
    hardwareActive?: boolean
    autoStart?: boolean
  }): void {
    if (params.state) this.state = params.state
    if (typeof params.hardwareActive === 'boolean') this.hardwareActive = params.hardwareActive
    if (typeof params.autoStart === 'boolean') this.autoStart = params.autoStart

    if (this.tray) {
      this.tray.setImage(createTrayIcon(STATE_COLORS[this.state]))
      this.tray.setToolTip(
        `AgentGlow — ${STATE_LABELS[this.state]} (${this.hardwareActive ? '已接管' : '未开启'})`
      )
      this.refreshMenu()
    }
  }

  public destroy(): void {
    if (this.tray) {
      this.tray.destroy()
      this.tray = null
    }
  }

  private refreshMenu(): void {
    if (!this.tray) return
    const menu = Menu.buildFromTemplate([
      {
        label: `状态：${STATE_LABELS[this.state]}`,
        enabled: false
      },
      { type: 'separator' },
      {
        label: '打开 AgentGlow 控制台',
        click: () => this.callbacks.onShowWindow()
      },
      {
        label: this.hardwareActive ? '✓ 已开启光源接管（点击停止）' : '开启光源接管',
        click: () => this.callbacks.onToggleHardware()
      },
      {
        label: '归零状态（归还系统灯效）',
        click: () => this.callbacks.onResetState()
      },
      { type: 'separator' },
      {
        label: '开机自动后台启动',
        type: 'checkbox',
        checked: this.autoStart,
        click: () => this.callbacks.onToggleAutoStart()
      },
      { type: 'separator' },
      {
        label: `完全退出 ${app.getName()}（恢复系统灯效与休眠）`,
        click: () => this.callbacks.onQuit()
      }
    ])
    this.tray.setContextMenu(menu)
  }
}

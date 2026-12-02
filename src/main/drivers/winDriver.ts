import { app } from 'electron'
import { ChildProcess, spawn } from 'child_process'
import fs from 'fs'
import path from 'path'
import readline from 'readline'
import { AgentLightState } from '../stateEngine'
import { LightGroupId } from '../settingsStore'

export interface WinLampDeviceInfo {
  id: string
  name: string
  group: LightGroupId
  lampCount: number
}

export interface WinDriverStatus {
  hardwareActive: boolean
  winDevices: WinLampDeviceInfo[]
  winSidecarAvailable: boolean
  devicePriority: LightGroupId[]
  enabledGroups: LightGroupId[]
  applyAllEnabled: boolean
}

export class WinLampArrayDriver {
  private active = false
  private currentState: AgentLightState = 'idle'
  private devicePriority: LightGroupId[] = ['peripheral', 'chassis', 'custom']
  private enabledGroups: LightGroupId[] = ['peripheral', 'chassis', 'custom']
  private applyAllEnabled = true

  private sidecar: ChildProcess | null = null
  private devices: WinLampDeviceInfo[] = []
  private onDevicesChangeCb: (() => void) | null = null

  public onDevicesChange(cb: () => void): void {
    this.onDevicesChangeCb = cb
  }

  public getSidecarPath(): string {
    if (app.isPackaged) {
      return path.join(
        process.resourcesPath,
        'app.asar.unpacked',
        'resources',
        'win',
        'AgentGlow.WinLight.exe'
      )
    }
    return path.join(app.getAppPath(), 'resources', 'win', 'AgentGlow.WinLight.exe')
  }

  public getStatus(): WinDriverStatus {
    return {
      hardwareActive: this.active,
      winDevices: this.devices,
      winSidecarAvailable: fs.existsSync(this.getSidecarPath()),
      devicePriority: [...this.devicePriority],
      enabledGroups: [...this.enabledGroups],
      applyAllEnabled: this.applyAllEnabled
    }
  }

  public setState(state: AgentLightState): void {
    if (this.currentState === state) return
    this.currentState = state
    if (this.active) {
      this.syncSidecar()
    }
  }

  public setOptions(opts: {
    devicePriority?: LightGroupId[]
    enabledGroups?: LightGroupId[]
    applyAllEnabled?: boolean
  }): void {
    if (Array.isArray(opts.devicePriority) && opts.devicePriority.length > 0) {
      this.devicePriority = opts.devicePriority
    }
    if (Array.isArray(opts.enabledGroups)) {
      this.enabledGroups = opts.enabledGroups
    }
    if (typeof opts.applyAllEnabled === 'boolean') {
      this.applyAllEnabled = opts.applyAllEnabled
    }
    if (this.active && this.sidecar) {
      this.sendCommand({
        cmd: 'config',
        priority: this.devicePriority,
        enabledGroups: this.enabledGroups,
        applyAllEnabled: this.applyAllEnabled
      })
    }
  }

  public start(): void {
    this.active = true
    this.syncSidecar()
  }

  public stop(): void {
    this.active = false
    this.stopSidecar()
  }

  private syncSidecar(): void {
    // Exiting the LampArray sidecar when idle guarantees immediate handback to Windows 11 system lighting
    if (this.currentState === 'idle') {
      this.stopSidecar()
      return
    }
    this.ensureSidecar()
    this.sendCommand({
      cmd: 'config',
      priority: this.devicePriority,
      enabledGroups: this.enabledGroups,
      applyAllEnabled: this.applyAllEnabled
    })
    this.sendCommand({ cmd: 'state', state: this.currentState })
  }

  private ensureSidecar(): void {
    if (this.sidecar && !this.sidecar.killed) return
    const exePath = this.getSidecarPath()
    if (!fs.existsSync(exePath)) return

    const proc = spawn(exePath, [], {
      stdio: ['pipe', 'pipe', 'ignore'],
      windowsHide: true
    })
    this.sidecar = proc

    if (proc.stdout) {
      const rl = readline.createInterface({ input: proc.stdout })
      rl.on('line', (line) => {
        try {
          const evt = JSON.parse(line) as { type?: string; devices?: WinLampDeviceInfo[] }
          if (evt.type === 'devices' && Array.isArray(evt.devices)) {
            this.devices = evt.devices
            this.onDevicesChangeCb?.()
          }
        } catch {
          // ignore
        }
      })
    }

    proc.on('exit', () => {
      if (this.sidecar === proc) this.sidecar = null
    })
  }

  private sendCommand(payload: Record<string, unknown>): void {
    if (!this.sidecar || !this.sidecar.stdin || this.sidecar.killed) return
    try {
      this.sidecar.stdin.write(JSON.stringify(payload) + '\n')
    } catch {
      // ignore
    }
  }

  private stopSidecar(): void {
    if (!this.sidecar) return
    const proc = this.sidecar
    this.sidecar = null
    try {
      proc.stdin?.write(JSON.stringify({ cmd: 'quit' }) + '\n')
    } catch {
      // ignore
    }
    setTimeout(() => {
      if (!proc.killed) proc.kill()
    }, 200)
  }
}

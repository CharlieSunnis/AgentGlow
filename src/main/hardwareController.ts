import { AgentLightState } from './stateEngine'
import { LightGroupId } from './settingsStore'
import { MacMagSafeDriver } from './drivers/macDriver'
import { WinLampArrayDriver, WinLampDeviceInfo } from './drivers/winDriver'

export type { WinLampDeviceInfo }

export class HardwareController {
  private macDriver: MacMagSafeDriver | null = null
  private winDriver: WinLampArrayDriver | null = null

  constructor() {
    if (process.platform === 'darwin') {
      this.macDriver = new MacMagSafeDriver()
    } else if (process.platform === 'win32') {
      this.winDriver = new WinLampArrayDriver()
    }
  }

  public onLidChange(cb: (closed: boolean) => void): void {
    this.macDriver?.onLidChange(cb)
  }

  public onStatusChange(cb: () => void): void {
    this.macDriver?.onStatusChange(cb)
    this.winDriver?.onDevicesChange(cb)
  }

  public getStatus(): {
    hardwareActive: boolean
    lidOnly: boolean
    preventClamshellSleep: boolean
    lidClosed: boolean
    hasMacPrivilege: boolean
    sleepDisabledActual: boolean
    winDevices: WinLampDeviceInfo[]
    winSidecarAvailable: boolean
    devicePriority: LightGroupId[]
    enabledGroups: LightGroupId[]
    applyAllEnabled: boolean
  } {
    if (this.macDriver) {
      const m = this.macDriver.getStatus()
      return {
        ...m,
        winDevices: [],
        winSidecarAvailable: false,
        devicePriority: ['peripheral', 'chassis', 'custom'],
        enabledGroups: ['peripheral', 'chassis', 'custom'],
        applyAllEnabled: true
      }
    }
    if (this.winDriver) {
      const w = this.winDriver.getStatus()
      return {
        hardwareActive: w.hardwareActive,
        lidOnly: false,
        preventClamshellSleep: false,
        lidClosed: false,
        hasMacPrivilege: true,
        sleepDisabledActual: false,
        winDevices: w.winDevices,
        winSidecarAvailable: w.winSidecarAvailable,
        devicePriority: w.devicePriority,
        enabledGroups: w.enabledGroups,
        applyAllEnabled: w.applyAllEnabled
      }
    }
    return {
      hardwareActive: false,
      lidOnly: false,
      preventClamshellSleep: false,
      lidClosed: false,
      hasMacPrivilege: true,
      sleepDisabledActual: false,
      winDevices: [],
      winSidecarAvailable: false,
      devicePriority: ['peripheral', 'chassis', 'custom'],
      enabledGroups: ['peripheral', 'chassis', 'custom'],
      applyAllEnabled: true
    }
  }

  public async setupMacPrivilege(): Promise<{ ok: boolean; message: string }> {
    if (!this.macDriver) {
      return { ok: true, message: '非 macOS 平台无需此授权' }
    }
    return this.macDriver.setupPrivilege()
  }

  public setForcePreview(force: boolean): void {
    this.macDriver?.setForcePreview(force)
  }

  public setState(state: AgentLightState): void {
    this.macDriver?.setState(state)
    this.winDriver?.setState(state)
  }

  public setOptions(opts: {
    lidOnly?: boolean
    preventClamshellSleep?: boolean
    devicePriority?: LightGroupId[]
    enabledGroups?: LightGroupId[]
    applyAllEnabled?: boolean
  }): void {
    this.macDriver?.setOptions({
      lidOnly: opts.lidOnly,
      preventClamshellSleep: opts.preventClamshellSleep
    })
    this.winDriver?.setOptions({
      devicePriority: opts.devicePriority,
      enabledGroups: opts.enabledGroups,
      applyAllEnabled: opts.applyAllEnabled
    })
  }

  public start(): void {
    this.macDriver?.start()
    this.winDriver?.start()
  }

  public stop(): void {
    this.macDriver?.stop()
    this.winDriver?.stop()
  }
}

import { app } from 'electron'
import fs from 'fs'
import path from 'path'

export type LightGroupId = 'chassis' | 'peripheral' | 'custom'

export interface AppSettings {
  lidOnly: boolean
  preventClamshellSleep: boolean
  autoStart: boolean
  autoActivateOnLaunch: boolean
  minimizeToTray: boolean
  devicePriority: LightGroupId[]
  enabledGroups: LightGroupId[]
  applyAllEnabled: boolean
}

const DEFAULT_SETTINGS: AppSettings = {
  lidOnly: true,
  preventClamshellSleep: true,
  autoStart: false,
  autoActivateOnLaunch: true,
  minimizeToTray: true,
  devicePriority: ['peripheral', 'chassis', 'custom'],
  enabledGroups: ['peripheral', 'chassis', 'custom'],
  applyAllEnabled: true
}

export class SettingsStore {
  private filePath: string
  private settings: AppSettings

  constructor() {
    this.filePath = path.join(app.getPath('userData'), 'agentglow-settings.json')
    this.settings = this.load()
  }

  public get(): AppSettings {
    return { ...this.settings }
  }

  public update(patch: Partial<AppSettings>): AppSettings {
    this.settings = {
      ...this.settings,
      ...patch
    }
    this.save()
    return this.get()
  }

  private load(): AppSettings {
    try {
      if (!fs.existsSync(this.filePath)) return { ...DEFAULT_SETTINGS }
      const raw = fs.readFileSync(this.filePath, 'utf8')
      const parsed = JSON.parse(raw) as Partial<AppSettings>
      return {
        ...DEFAULT_SETTINGS,
        ...parsed,
        devicePriority:
          Array.isArray(parsed.devicePriority) && parsed.devicePriority.length === 3
            ? parsed.devicePriority
            : DEFAULT_SETTINGS.devicePriority,
        enabledGroups: Array.isArray(parsed.enabledGroups)
          ? parsed.enabledGroups
          : DEFAULT_SETTINGS.enabledGroups
      }
    } catch {
      return { ...DEFAULT_SETTINGS }
    }
  }

  private save(): void {
    try {
      fs.mkdirSync(path.dirname(this.filePath), { recursive: true })
      fs.writeFileSync(this.filePath, JSON.stringify(this.settings, null, 2) + '\n', 'utf8')
    } catch (err) {
      console.error('[SettingsStore] Failed to save settings:', err)
    }
  }
}

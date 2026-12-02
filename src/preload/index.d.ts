import { ElectronAPI } from '@electron-toolkit/preload'

export type AgentLightState = 'idle' | 'working' | 'waiting' | 'done' | 'error'
export type AgentId =
  | 'antigravity'
  | 'claude-code'
  | 'cursor'
  | 'gemini-cli'
  | 'codex'
  | 'windsurf'
export type LightGroupId = 'chassis' | 'peripheral' | 'custom'

export interface SystemInfo {
  appName: string
  appVersion: string
  platform: NodeJS.Platform
  arch: string
  osRelease: string
  electron: string
  chrome: string
  node: string
}

export interface AgentSession {
  id: string
  agent: string
  state: AgentLightState
  detail?: string
  updatedAt: number
}

export interface AgentEventLog {
  id: string
  timestamp: number
  agent: string
  sessionId: string
  state: AgentLightState
  detail?: string
}

export interface WinLampDeviceInfo {
  id: string
  name: string
  group: LightGroupId
  lampCount: number
}

export interface GlowOptionsPatch {
  lidOnly?: boolean
  preventClamshellSleep?: boolean
  autoStart?: boolean
  autoActivateOnLaunch?: boolean
  minimizeToTray?: boolean
  devicePriority?: LightGroupId[]
  enabledGroups?: LightGroupId[]
  applyAllEnabled?: boolean
}

export interface GlowSnapshot {
  effectiveState: AgentLightState
  sessions: AgentSession[]
  logs: AgentEventLog[]
  lidClosed: boolean
  hardwareActive: boolean
  lidOnly: boolean
  preventClamshellSleep: boolean
  autoStart: boolean
  autoActivateOnLaunch: boolean
  minimizeToTray: boolean
  devicePriority: LightGroupId[]
  enabledGroups: LightGroupId[]
  applyAllEnabled: boolean
  hasMacPrivilege: boolean
  sleepDisabledActual: boolean
  winDevices: WinLampDeviceInfo[]
  winSidecarAvailable: boolean
  serverPort: number
  platform: NodeJS.Platform
}

export interface AgentIntegrationStatus {
  id: AgentId
  name: string
  description: string
  configPath: string
  detected: boolean
  installed: boolean
  events: string[]
}

export interface AppAPI {
  getSystemInfo: () => Promise<SystemInfo>
  openExternal: (url: string) => Promise<void>
  getSnapshot: () => Promise<GlowSnapshot>
  setHardwareActive: (active: boolean) => Promise<GlowSnapshot>
  setOptions: (opts: GlowOptionsPatch) => Promise<GlowSnapshot>
  setupMacPrivilege: () => Promise<{ ok: boolean; message: string }>
  openWinLightingSettings: () => Promise<{ ok: boolean }>
  triggerState: (state: AgentLightState, agent?: string) => Promise<GlowSnapshot>
  resetStates: () => Promise<GlowSnapshot>
  listAgents: () => Promise<AgentIntegrationStatus[]>
  installAgent: (id: AgentId) => Promise<AgentIntegrationStatus[]>
  uninstallAgent: (id: AgentId) => Promise<AgentIntegrationStatus[]>
  installAllAgents: () => Promise<AgentIntegrationStatus[]>
  onSnapshot: (callback: (snapshot: GlowSnapshot) => void) => () => void
}

declare global {
  interface Window {
    electron: ElectronAPI
    api: AppAPI
  }
}

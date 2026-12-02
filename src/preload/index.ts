import { contextBridge, ipcRenderer } from 'electron'
import { electronAPI } from '@electron-toolkit/preload'
import type {
  AgentId,
  AgentIntegrationStatus,
  AgentLightState,
  GlowOptionsPatch,
  GlowSnapshot,
  SystemInfo
} from './index.d'

const api = {
  getSystemInfo: (): Promise<SystemInfo> => ipcRenderer.invoke('app:getSystemInfo'),
  openExternal: (url: string): Promise<void> => ipcRenderer.invoke('app:openExternal', url),

  getSnapshot: (): Promise<GlowSnapshot> => ipcRenderer.invoke('glow:getSnapshot'),
  setHardwareActive: (active: boolean): Promise<GlowSnapshot> =>
    ipcRenderer.invoke('glow:setHardwareActive', active),
  setOptions: (opts: GlowOptionsPatch): Promise<GlowSnapshot> =>
    ipcRenderer.invoke('glow:setOptions', opts),
  setupMacPrivilege: (): Promise<{ ok: boolean; message: string }> =>
    ipcRenderer.invoke('glow:setupMacPrivilege'),
  openWinLightingSettings: (): Promise<{ ok: boolean }> =>
    ipcRenderer.invoke('glow:openWinLightingSettings'),
  triggerState: (state: AgentLightState, agent?: string): Promise<GlowSnapshot> =>
    ipcRenderer.invoke('glow:triggerState', state, agent),
  resetStates: (): Promise<GlowSnapshot> => ipcRenderer.invoke('glow:resetStates'),

  listAgents: (): Promise<AgentIntegrationStatus[]> => ipcRenderer.invoke('glow:listAgents'),
  installAgent: (id: AgentId): Promise<AgentIntegrationStatus[]> =>
    ipcRenderer.invoke('glow:installAgent', id),
  uninstallAgent: (id: AgentId): Promise<AgentIntegrationStatus[]> =>
    ipcRenderer.invoke('glow:uninstallAgent', id),
  installAllAgents: (): Promise<AgentIntegrationStatus[]> =>
    ipcRenderer.invoke('glow:installAllAgents'),

  onSnapshot: (callback: (snapshot: GlowSnapshot) => void): (() => void) => {
    const handler = (_event: Electron.IpcRendererEvent, snapshot: GlowSnapshot): void => {
      callback(snapshot)
    }
    ipcRenderer.on('glow:snapshot', handler)
    return () => ipcRenderer.removeListener('glow:snapshot', handler)
  }
}

if (process.contextIsolated) {
  try {
    contextBridge.exposeInMainWorld('electron', electronAPI)
    contextBridge.exposeInMainWorld('api', api)
  } catch (error) {
    console.error(error)
  }
} else {
  // @ts-ignore (define in dts)
  window.electron = electronAPI
  // @ts-ignore (define in dts)
  window.api = api
}

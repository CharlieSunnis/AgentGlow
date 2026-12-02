export type AgentLightState = 'idle' | 'working' | 'waiting' | 'done' | 'error'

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

export interface EngineSnapshot {
  effectiveState: AgentLightState
  sessions: AgentSession[]
  logs: AgentEventLog[]
  lidClosed: boolean
  hardwareActive: boolean
  lidOnly: boolean
  preventClamshellSleep: boolean
  serverPort: number
  platform: NodeJS.Platform
}

const STATE_PRIORITY: Record<AgentLightState, number> = {
  error: 4,
  waiting: 3,
  working: 2,
  done: 1,
  idle: 0
}

const VALID_STATES = new Set<AgentLightState>(['idle', 'working', 'waiting', 'done', 'error'])

export function normalizeState(raw: string): AgentLightState | null {
  const s = raw.trim().toLowerCase()
  if (VALID_STATES.has(s as AgentLightState)) {
    return s as AgentLightState
  }
  return null
}

export class AgentStateEngine {
  private sessions = new Map<string, AgentSession>()
  private logs: AgentEventLog[] = []
  private listeners = new Set<(state: AgentLightState) => void>()
  private doneExpireTimer: NodeJS.Timeout | null = null
  private lastEffective: AgentLightState = 'idle'

  public onChange(listener: (state: AgentLightState) => void): () => void {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  public report(agent: string, state: AgentLightState, sessionId = 'default', detail?: string): void {
    const key = `${agent}:${sessionId}`
    const now = Date.now()

    if (state === 'idle') {
      this.sessions.delete(key)
    } else {
      this.sessions.set(key, {
        id: key,
        agent,
        state,
        detail,
        updatedAt: now
      })
    }

    this.logs.unshift({
      id: `${now}-${Math.random().toString(36).slice(2, 7)}`,
      timestamp: now,
      agent,
      sessionId,
      state,
      detail
    })
    if (this.logs.length > 40) {
      this.logs.length = 40
    }

    this.scheduleDoneCleanup()
    this.emitIfChanged(true)
  }

  public clearAll(): void {
    this.sessions.clear()
    this.emitIfChanged(true)
  }

  public clearDoneSessions(): void {
    let changed = false
    for (const [key, session] of this.sessions.entries()) {
      if (session.state === 'done') {
        this.sessions.delete(key)
        changed = true
      }
    }
    if (changed) {
      this.emitIfChanged(true)
    }
  }

  public getEffectiveState(): AgentLightState {
    let best: AgentLightState = 'idle'
    let bestScore = 0
    const now = Date.now()

    for (const [key, session] of this.sessions.entries()) {
      // Auto-expire stale working/done sessions after 30 min / 60s
      if (session.state === 'done' && now - session.updatedAt > 60_000) {
        this.sessions.delete(key)
        continue
      }
      if (now - session.updatedAt > 30 * 60_000) {
        this.sessions.delete(key)
        continue
      }
      const score = STATE_PRIORITY[session.state]
      if (score > bestScore) {
        bestScore = score
        best = session.state
      }
    }
    return best
  }

  public getSessions(): AgentSession[] {
    return Array.from(this.sessions.values()).sort((a, b) => b.updatedAt - a.updatedAt)
  }

  public getLogs(): AgentEventLog[] {
    return this.logs
  }

  private scheduleDoneCleanup(): void {
    if (this.doneExpireTimer) {
      clearTimeout(this.doneExpireTimer)
    }
    this.doneExpireTimer = setTimeout(() => {
      const prev = this.lastEffective
      const next = this.getEffectiveState()
      if (prev !== next) {
        this.emitIfChanged(true)
      }
    }, 61_000)
  }

  private emitIfChanged(force = false): void {
    const next = this.getEffectiveState()
    if (force || next !== this.lastEffective) {
      this.lastEffective = next
      for (const listener of this.listeners) {
        listener(next)
      }
    }
  }
}

import { app } from 'electron'
import { ChildProcess, execFile, execFileSync, spawn } from 'child_process'
import fs from 'fs'
import os from 'os'
import path from 'path'
import { AgentLightState } from '../stateEngine'

type LedColor = 'system' | 'off' | 'green' | 'orange'
type PatternStep = [LedColor, number]

// Validated Apple Silicon MagSafe 3 zero-conflict light language
// Generous dwell times (>=350ms) so the MagSafe 3 1-wire MCU never drops or merges frames
const MAC_PATTERNS: Record<AgentLightState, PatternStep[]> = {
  idle: [['system', 2000]],
  working: [
    ['green', 420],
    ['off', 380],
    ['green', 420],
    ['off', 1800]
  ],
  waiting: [
    ['green', 380],
    ['off', 350],
    ['green', 380],
    ['off', 350],
    ['green', 380],
    ['off', 1400]
  ],
  done: [
    ['green', 1100],
    ['orange', 1100]
  ],
  error: [
    ['orange', 450],
    ['green', 450]
  ]
}

export interface MacDriverStatus {
  hardwareActive: boolean
  lidOnly: boolean
  preventClamshellSleep: boolean
  lidClosed: boolean
  hasMacPrivilege: boolean
  sleepDisabledActual: boolean
}

export class MacMagSafeDriver {
  private active = false
  private lidOnly = true
  private forcePreview = false
  private preventClamshellSleep = true
  private currentState: AgentLightState = 'idle'
  private lidClosed = false
  private sleepDisabledActual = false
  private lastHwColor: LedColor | null = null
  private stepIndex = 0
  private loopTimer: NodeJS.Timeout | null = null
  private pollTimer: NodeJS.Timeout | null = null
  private caffeinateProc: ChildProcess | null = null

  private onLidChangeCb: ((closed: boolean) => void) | null = null
  private onStatusChangeCb: (() => void) | null = null

  public onLidChange(cb: (closed: boolean) => void): void {
    this.onLidChangeCb = cb
  }

  public onStatusChange(cb: () => void): void {
    this.onStatusChangeCb = cb
  }

  public getMagSafeBinaryPath(): string {
    if (app.isPackaged) {
      return path.join(process.resourcesPath, 'app.asar.unpacked', 'resources', 'mac', 'magsafe_led')
    }
    return path.join(app.getAppPath(), 'resources', 'mac', 'magsafe_led')
  }

  public checkPrivilege(): boolean {
    const binPath = this.getMagSafeBinaryPath()
    if (!fs.existsSync(binPath)) return false
    try {
      execFileSync('/usr/bin/sudo', ['-n', binPath, 'read'], { stdio: 'ignore' })
      return true
    } catch {
      return false
    }
  }

  public readActualSleepDisabled(): boolean {
    try {
      const out = execFileSync('/usr/bin/pmset', ['-g'], { encoding: 'utf8' })
      return /SleepDisabled\s+1\b/.test(out)
    } catch {
      return false
    }
  }

  public getStatus(): MacDriverStatus {
    this.sleepDisabledActual = this.readActualSleepDisabled()
    return {
      hardwareActive: this.active,
      lidOnly: this.lidOnly,
      preventClamshellSleep: this.preventClamshellSleep,
      lidClosed: this.lidClosed,
      hasMacPrivilege: this.checkPrivilege(),
      sleepDisabledActual: this.sleepDisabledActual
    }
  }

  public async setupPrivilege(): Promise<{ ok: boolean; message: string }> {
    const user = os.userInfo().username
    const binPath = this.getMagSafeBinaryPath()
    const escapedBin = binPath.replace(/ /g, '\\ ')
    const rule = `${user} ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, ${escapedBin}`
    const shellCmd = `printf '%s\\n' '${rule}' > /etc/sudoers.d/agentglow && chmod 440 /etc/sudoers.d/agentglow && visudo -cf /etc/sudoers.d/agentglow`
    const appleScript = `do shell script "${shellCmd.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}" with administrator privileges`

    return new Promise((resolve) => {
      execFile('/usr/bin/osascript', ['-e', appleScript], (err, _stdout, stderr) => {
        if (err) {
          resolve({
            ok: false,
            message: stderr?.trim() || err.message || '管理员授权已取消'
          })
          return
        }
        // CRITICAL FIX: immediately re-apply clamshell no-sleep & LED loop now that privilege exists!
        if (this.active && this.preventClamshellSleep) {
          this.enableNoSleep()
        }
        if (this.active) {
          this.restartPatternLoop()
        }
        this.onStatusChangeCb?.()
        resolve({ ok: true, message: '已授予 MagSafe 指示灯与合盖防休眠免密权限，并立即生效' })
      })
    })
  }

  public setForcePreview(force: boolean): void {
    this.forcePreview = force
    if (this.active) {
      this.restartPatternLoop()
    }
  }

  public setState(state: AgentLightState): void {
    if (this.currentState === state) return
    this.currentState = state
    this.stepIndex = 0
    if (this.active) {
      this.restartPatternLoop()
    }
  }

  public setOptions(opts: { lidOnly?: boolean; preventClamshellSleep?: boolean }): void {
    if (typeof opts.lidOnly === 'boolean') {
      this.lidOnly = opts.lidOnly
    }
    if (typeof opts.preventClamshellSleep === 'boolean') {
      this.preventClamshellSleep = opts.preventClamshellSleep
      if (this.active) {
        if (this.preventClamshellSleep) this.enableNoSleep()
        else this.disableNoSleep()
      }
    }
    if (this.active) {
      this.restartPatternLoop()
    }
    this.onStatusChangeCb?.()
  }

  public start(): void {
    this.active = true
    if (this.preventClamshellSleep) {
      this.enableNoSleep()
    }
    this.startPolling()
    this.restartPatternLoop()
    this.onStatusChangeCb?.()
  }

  public stop(): void {
    this.active = false
    this.forcePreview = false
    if (this.loopTimer) {
      clearTimeout(this.loopTimer)
      this.loopTimer = null
    }
    if (this.pollTimer) {
      clearInterval(this.pollTimer)
      this.pollTimer = null
    }
    this.disableNoSleep()
    this.writeLed('system')
    this.lastHwColor = null
    this.onStatusChangeCb?.()
  }

  private enableNoSleep(): void {
    try {
      execFileSync('/usr/bin/sudo', ['-n', '/usr/bin/pmset', '-a', 'disablesleep', '1'], {
        stdio: 'ignore'
      })
    } catch {
      // Not yet authorized; UI will show sleepDisabledActual=false
    }
    if (!this.caffeinateProc) {
      this.caffeinateProc = spawn('/usr/bin/caffeinate', ['-s'], { stdio: 'ignore' })
    }
    this.sleepDisabledActual = this.readActualSleepDisabled()
  }

  private disableNoSleep(): void {
    if (this.caffeinateProc) {
      this.caffeinateProc.kill()
      this.caffeinateProc = null
    }
    try {
      execFileSync('/usr/bin/sudo', ['-n', '/usr/bin/pmset', '-a', 'disablesleep', '0'], {
        stdio: 'ignore'
      })
    } catch {
      // ignore if not authorized
    }
    this.sleepDisabledActual = this.readActualSleepDisabled()
  }

  private startPolling(): void {
    if (this.pollTimer) return
    const check = (): void => {
      execFile('/usr/sbin/ioreg', ['-r', '-k', 'AppleClamshellState', '-d', '4'], (err, stdout) => {
        if (err) return
        const closed = stdout.includes('"AppleClamshellState" = Yes')
        if (closed !== this.lidClosed) {
          this.lidClosed = closed
          this.onLidChangeCb?.(closed)
          this.restartPatternLoop()
        }
      })

      // Keep actual SleepDisabled synced in case user granted privilege or macOS toggled it
      const actual = this.readActualSleepDisabled()
      if (actual !== this.sleepDisabledActual) {
        this.sleepDisabledActual = actual
        this.onStatusChangeCb?.()
      }
    }
    check()
    this.pollTimer = setInterval(check, 1000)
  }

  private loopGeneration = 0

  private restartPatternLoop(): void {
    this.loopGeneration += 1
    const gen = this.loopGeneration
    if (this.loopTimer) {
      clearTimeout(this.loopTimer)
      this.loopTimer = null
    }
    if (!this.active) return

    const scheduleNext = (ms: number): void => {
      if (!this.active || gen !== this.loopGeneration) return
      this.loopTimer = setTimeout(tick, ms)
    }

    const tick = (): void => {
      if (!this.active || gen !== this.loopGeneration) return

      if (this.lidOnly && !this.lidClosed && !this.forcePreview) {
        if (this.lastHwColor !== 'system') {
          this.lastHwColor = 'system'
          this.writeLed('system', () => scheduleNext(800))
        } else {
          scheduleNext(800)
        }
        return
      }

      if (this.currentState === 'idle') {
        if (this.lastHwColor !== 'system') {
          this.lastHwColor = 'system'
          this.writeLed('system', () => scheduleNext(1500))
        } else {
          scheduleNext(1500)
        }
        return
      }

      const pattern = MAC_PATTERNS[this.currentState] || MAC_PATTERNS.idle
      const [color, ms] = pattern[this.stepIndex % pattern.length]
      this.stepIndex = (this.stepIndex + 1) % pattern.length

      this.lastHwColor = color
      // Strictly chain next frame AFTER SMC write finishes so commands never overlap
      this.writeLed(color, () => scheduleNext(ms))
    }

    tick()
  }

  private writeLed(color: LedColor, onDone?: () => void): void {
    const bin = this.getMagSafeBinaryPath()
    if (!fs.existsSync(bin)) {
      onDone?.()
      return
    }
    execFile('/usr/bin/sudo', ['-n', bin, color], () => {
      onDone?.()
    })
  }
}

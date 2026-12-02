import React, { useEffect, useState } from 'react'
import {
  Activity,
  AlertTriangle,
  ArrowDown,
  ArrowUp,
  CheckCircle2,
  Copy,
  ExternalLink,
  Keyboard,
  Laptop,
  Monitor,
  Plug,
  Power,
  RotateCcw,
  ShieldCheck,
  Sliders,
  Sparkles,
  Terminal,
  Trash2,
  Zap
} from 'lucide-react'
import type {
  AgentId,
  AgentIntegrationStatus,
  AgentLightState,
  GlowSnapshot,
  LightGroupId
} from '../../preload/index.d'
import { Button } from '@renderer/components/ui/button'
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle
} from '@renderer/components/ui/card'
import { Badge } from '@renderer/components/ui/badge'

type SimColor = 'system' | 'off' | 'green' | 'orange'

const MAC_SIM_PATTERNS: Record<AgentLightState, Array<[SimColor, number]>> = {
  idle: [['system', 1500]],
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

const STATE_META: Record<
  AgentLightState,
  { label: string; macRhythm: string; winRhythm: string; badgeClass: string }
> = {
  idle: {
    label: '空闲 (系统默认)',
    macRhythm: '归还原生充电指示灯 (0x00)',
    winRhythm: '归还 Win11 系统默认灯效',
    badgeClass: 'bg-zinc-800 text-zinc-300 border-zinc-700'
  },
  working: {
    label: '运行中',
    macRhythm: '绿色双闪心跳（示意合盖运行中）',
    winRhythm: '中点扩散光效（示意可以离开）',
    badgeClass: 'bg-emerald-500/15 text-emerald-300 border-emerald-500/40'
  },
  waiting: {
    label: '等待决策',
    macRhythm: '绿色轻快三连闪（示意快速决策）',
    winRhythm: '快速收缩三次到中点（示意快速决策）',
    badgeClass: 'bg-amber-500/15 text-amber-300 border-amber-500/40'
  },
  done: {
    label: '任务完成',
    macRhythm: '绿 ↔ 橙 慢速交替（示意靠近验收）',
    winRhythm: '周围收缩至中点（示意靠近验收）',
    badgeClass: 'bg-teal-500/15 text-teal-300 border-teal-500/40'
  },
  error: {
    label: '异常报错',
    macRhythm: '橙 ↔ 绿 快速交替（高优先警报）',
    winRhythm: '收缩 + 扩散交替波（红橙警报）',
    badgeClass: 'bg-rose-500/15 text-rose-300 border-rose-500/40'
  }
}

const GROUP_META: Record<LightGroupId, { label: string; desc: string }> = {
  peripheral: { label: '外设灯源', desc: '键盘、鼠标、耳机、手柄 (推荐空间波纹)' },
  chassis: { label: '主机光源', desc: '机箱风扇、主板、显卡、内存条 RGB' },
  custom: { label: '自定义灯源', desc: '桌搭灯带、氛围灯、扩展 HID LampArray' }
}

function gaussian(d: number, center: number, width: number): number {
  const diff = d - center
  return Math.exp(-(diff * diff) / (2 * width * width))
}

function evalSpatialKeyColor(state: AgentLightState, d: number, t: number): string {
  if (state === 'idle') return 'rgb(39, 39, 42)'
  if (state === 'working') {
    const wavePos = (t % 1.8) / 1.8
    const k = Math.min(1, 0.1 + gaussian(d, wavePos, 0.22) * 0.9)
    return `rgb(${Math.round(16 * k)}, ${Math.round(210 * k)}, ${Math.round(155 * k)})`
  }
  if (state === 'waiting') {
    const cycle = t % 2.0
    if (cycle < 1.05) {
      const wavePos = 1 - (cycle % 0.35) / 0.35
      const k = gaussian(d, wavePos, 0.18)
      return `rgb(${Math.round(255 * k)}, ${Math.round(175 * k)}, ${Math.round(18 * k)})`
    }
    const dot = Math.max(0, Math.min(1, (0.28 - d) * 3.5)) * 0.45
    return `rgb(${Math.round(245 * dot)}, ${Math.round(160 * dot)}, ${Math.round(20 * dot)})`
  }
  if (state === 'done') {
    const wavePos = 1 - (t % 1.5) / 1.5
    const k = Math.min(1, (1 - d) * 0.14 + gaussian(d, wavePos, 0.2) * 0.9)
    return `rgb(${Math.round(40 * k)}, ${Math.round(255 * k)}, ${Math.round(150 * k)})`
  }
  const cycle = t % 1.1
  const shrinking = cycle < 0.55
  const phase = (cycle % 0.55) / 0.55
  const wavePos = shrinking ? 1 - phase : phase
  const k = Math.min(1, 0.12 + gaussian(d, wavePos, 0.24) * 0.88)
  return shrinking
    ? `rgb(${Math.round(255 * k)}, ${Math.round(35 * k)}, ${Math.round(35 * k)})`
    : `rgb(${Math.round(255 * k)}, ${Math.round(105 * k)}, ${Math.round(18 * k)})`
}

const KB_COLS = 11
const KB_ROWS = 3

function SpatialKeyboardPreview({ state }: { state: AgentLightState }): React.JSX.Element {
  const [tick, setTick] = useState(0)

  useEffect(() => {
    const start = performance.now()
    let raf = 0
    const frame = (): void => {
      setTick((performance.now() - start) / 1000)
      raf = requestAnimationFrame(frame)
    }
    raf = requestAnimationFrame(frame)
    return () => cancelAnimationFrame(raf)
  }, [state])

  return (
    <div className="flex flex-col gap-1 rounded-xl border border-zinc-800 bg-zinc-950 p-3">
      {Array.from({ length: KB_ROWS }).map((_, r) => (
        <div key={r} className="flex gap-1">
          {Array.from({ length: KB_COLS }).map((__, c) => {
            const dx = (c - (KB_COLS - 1) / 2) / ((KB_COLS - 1) / 2)
            const dy = (r - (KB_ROWS - 1) / 2) / ((KB_ROWS - 1) / 2)
            const d = Math.min(1, Math.sqrt(dx * dx * 0.85 + dy * dy * 0.15))
            const bg = evalSpatialKeyColor(state, d, tick)
            return (
              <div
                key={c}
                className="h-3 w-4 rounded-[3px] transition-none"
                style={{ backgroundColor: bg }}
              />
            )
          })}
        </div>
      ))}
    </div>
  )
}

export default function App(): React.JSX.Element {
  const [snapshot, setSnapshot] = useState<GlowSnapshot | null>(null)
  const [agents, setAgents] = useState<AgentIntegrationStatus[]>([])
  const [simColor, setSimColor] = useState<SimColor>('system')
  const [toast, setToast] = useState<string | null>(null)
  const [busyId, setBusyId] = useState<string | null>(null)

  const showToast = (msg: string): void => {
    setToast(msg)
    setTimeout(() => setToast((prev) => (prev === msg ? null : prev)), 3200)
  }

  useEffect(() => {
    window.api.getSnapshot().then(setSnapshot).catch(console.error)
    window.api.listAgents().then(setAgents).catch(console.error)
    const unsubscribe = window.api.onSnapshot((next) => setSnapshot(next))
    return unsubscribe
  }, [])

  const isMac = snapshot?.platform === 'darwin'
  const effectiveState = snapshot?.effectiveState ?? 'idle'
  const meta = STATE_META[effectiveState]

  // Only run Mac MagSafe simulator on macOS
  useEffect(() => {
    if (!isMac) return
    const pattern = MAC_SIM_PATTERNS[effectiveState]
    let idx = 0
    let timer: ReturnType<typeof setTimeout> | null = null

    const step = (): void => {
      const [color, ms] = pattern[idx % pattern.length]
      setSimColor(color)
      idx = (idx + 1) % pattern.length
      timer = setTimeout(step, ms)
    }
    step()
    return () => {
      if (timer) clearTimeout(timer)
    }
  }, [isMac, effectiveState])

  const priorityList = snapshot?.devicePriority ?? ['peripheral', 'chassis', 'custom']
  const enabledGroups = snapshot?.enabledGroups ?? ['peripheral', 'chassis', 'custom']

  const ledVisualClass =
    simColor === 'green'
      ? 'bg-emerald-400 shadow-[0_0_24px_6px_rgba(52,211,153,0.75)]'
      : simColor === 'orange'
        ? 'bg-amber-400 shadow-[0_0_24px_6px_rgba(251,191,36,0.75)]'
        : simColor === 'off'
          ? 'bg-zinc-800 shadow-none'
          : 'bg-zinc-500/70 shadow-[0_0_12px_2px_rgba(161,161,170,0.35)]'

  const handleToggleHardware = async (): Promise<void> => {
    if (!snapshot) return
    const next = await window.api.setHardwareActive(!snapshot.hardwareActive)
    setSnapshot(next)
    showToast(next.hardwareActive ? '已开启光源接管引擎' : '已停止并归还系统默认设置')
  }

  const handleSetupPrivilege = async (): Promise<void> => {
    setBusyId('priv')
    try {
      const res = await window.api.setupMacPrivilege()
      showToast(res.message)
      const next = await window.api.getSnapshot()
      setSnapshot(next)
    } finally {
      setBusyId(null)
    }
  }

  const movePriority = async (index: number, delta: -1 | 1): Promise<void> => {
    const target = index + delta
    if (target < 0 || target >= priorityList.length) return
    const next = [...priorityList]
    ;[next[index], next[target]] = [next[target], next[index]]
    const snap = await window.api.setOptions({ devicePriority: next })
    setSnapshot(snap)
  }

  const toggleGroupEnabled = async (group: LightGroupId): Promise<void> => {
    const exists = enabledGroups.includes(group)
    const next = exists ? enabledGroups.filter((g) => g !== group) : [...enabledGroups, group]
    const snap = await window.api.setOptions({ enabledGroups: next })
    setSnapshot(snap)
  }

  const handleInstallAgent = async (id: AgentId): Promise<void> => {
    setBusyId(id)
    try {
      const updated = await window.api.installAgent(id)
      setAgents(updated)
      showToast(`已成功接入 ${id}`)
    } finally {
      setBusyId(null)
    }
  }

  const handleUninstallAgent = async (id: AgentId): Promise<void> => {
    setBusyId(id)
    try {
      const updated = await window.api.uninstallAgent(id)
      setAgents(updated)
      showToast(`已移除 ${id} 的灯光钩子`)
    } finally {
      setBusyId(null)
    }
  }

  const handleInstallAll = async (): Promise<void> => {
    setBusyId('all')
    try {
      const updated = await window.api.installAllAgents()
      setAgents(updated)
      showToast('已一键接入所有检测到的主流 Agent！')
    } finally {
      setBusyId(null)
    }
  }

  const copySnippet = (): void => {
    const port = snapshot?.serverPort ?? 4789
    navigator.clipboard.writeText(`curl -s http://127.0.0.1:${port}/state/working`)
    showToast('已复制通用 Webhook 测试命令')
  }

  return (
    <div className="flex h-screen flex-col bg-zinc-950 text-zinc-100">
      {/* Top draggable titlebar */}
      <header
        className={`app-drag flex h-12 shrink-0 items-center justify-between border-b border-zinc-800/80 bg-zinc-950/90 px-4 ${
          isMac ? 'pl-20' : 'pl-4'
        }`}
      >
        <div className="flex items-center gap-2.5">
          <div className="flex h-6 w-6 items-center justify-center rounded-md bg-emerald-500/20 text-emerald-400">
            <Sparkles className="h-3.5 w-3.5" />
          </div>
          <span className="text-sm font-semibold tracking-tight">AgentGlow</span>
          <Badge variant="info">
            {isMac ? 'macOS 版 · MagSafe 3' : 'Windows 版 · 动态光效'}
          </Badge>
        </div>

        <div className="app-no-drag flex items-center gap-2">
          <Badge variant={snapshot?.hardwareActive ? 'success' : 'default'}>
            <Activity className="h-3 w-3" />
            {snapshot?.hardwareActive ? '后台接管中' : '已暂停'}
          </Badge>
          <span className="font-mono text-xs text-zinc-500">
            127.0.0.1:{snapshot?.serverPort ?? 4789}
          </span>
        </div>
      </header>

      {/* Toast */}
      {toast && (
        <div className="fixed right-5 top-14 z-50 rounded-lg border border-emerald-500/30 bg-zinc-900/95 px-4 py-2 text-xs text-emerald-300 shadow-lg backdrop-blur">
          {toast}
        </div>
      )}

      {/* Main Content */}
      <main className="flex-1 overflow-y-auto p-6">
        <div className="mx-auto max-w-5xl space-y-5">
          {/* Platform-pure Hero Card */}
          <Card className="border-zinc-800 bg-gradient-to-br from-zinc-900 via-zinc-900 to-zinc-950">
            <CardContent className="p-6">
              <div className="flex flex-wrap items-center justify-between gap-4">
                <div className="flex flex-wrap items-center gap-5">
                  {isMac ? (
                    /* Mac Edition: MagSafe 3 LED Preview ONLY */
                    <div className="flex flex-col items-center gap-1.5">
                      <div className="flex h-16 w-16 items-center justify-center rounded-2xl border border-zinc-700/80 bg-zinc-950">
                        <div
                          className={`h-4 w-4 rounded-full transition-all duration-100 ${ledVisualClass}`}
                        />
                      </div>
                      <span className="text-[10px] text-zinc-500">MagSafe 3 指示灯</span>
                    </div>
                  ) : (
                    /* Windows Edition: Spatial Keyboard Wave Preview ONLY */
                    <div className="flex flex-col items-center gap-1.5">
                      <SpatialKeyboardPreview state={effectiveState} />
                      <span className="text-[10px] text-zinc-500">Win11 空间光效预览</span>
                    </div>
                  )}

                  <div className="space-y-1.5">
                    <div className="flex items-center gap-2">
                      <span className="text-lg font-bold text-white">{meta.label}</span>
                      <span
                        className={`inline-flex items-center rounded-full border px-2 py-0.5 text-[11px] font-medium ${meta.badgeClass}`}
                      >
                        {effectiveState.toUpperCase()}
                      </span>
                    </div>
                    <p className="text-xs text-zinc-400">
                      当前灯语：
                      <span className="text-zinc-200">
                        {isMac ? meta.macRhythm : meta.winRhythm}
                      </span>
                    </p>
                    <div className="flex flex-wrap items-center gap-3 text-[11px] text-zinc-500">
                      {isMac ? (
                        <>
                          <span className="inline-flex items-center gap-1">
                            <Laptop className="h-3 w-3" />
                            {snapshot?.lidClosed ? '屏幕：已合盖' : '屏幕：已打开'}
                          </span>
                          <span
                            className={`inline-flex items-center gap-1 ${
                              snapshot?.sleepDisabledActual
                                ? 'text-emerald-400'
                                : 'text-amber-400'
                            }`}
                          >
                            {snapshot?.sleepDisabledActual ? (
                              <CheckCircle2 className="h-3 w-3" />
                            ) : (
                              <AlertTriangle className="h-3 w-3" />
                            )}
                            {snapshot?.sleepDisabledActual
                              ? '合盖防休眠：已生效 (SleepDisabled=1)'
                              : '合盖防休眠：未生效'}
                          </span>
                        </>
                      ) : (
                        <span className="inline-flex items-center gap-1">
                          <Monitor className="h-3 w-3" />
                          已发现 {(snapshot?.winDevices ?? []).length} 个动态光效设备
                        </span>
                      )}
                      <span>活跃会话：{snapshot?.sessions.length ?? 0}</span>
                    </div>
                  </div>
                </div>

                <Button
                  onClick={handleToggleHardware}
                  variant={snapshot?.hardwareActive ? 'secondary' : 'primary'}
                  size="lg"
                >
                  <Power className="h-4 w-4" />
                  {snapshot?.hardwareActive ? '停止接管并归还系统' : '开启光源接管'}
                </Button>
              </div>

              {/* Quick test buttons */}
              <div className="mt-5 flex flex-wrap items-center gap-2 border-t border-zinc-800/80 pt-4">
                <span className="mr-1 text-xs text-zinc-500">实时试灯：</span>
                {(['working', 'waiting', 'done', 'error'] as AgentLightState[]).map((st) => (
                  <Button
                    key={st}
                    size="sm"
                    variant={effectiveState === st ? 'primary' : 'outline'}
                    onClick={() => window.api.triggerState(st)}
                  >
                    {STATE_META[st].label}
                  </Button>
                ))}
                <Button size="sm" variant="ghost" onClick={() => window.api.resetStates()}>
                  <RotateCcw className="h-3.5 w-3.5" />
                  归还系统灯效
                </Button>
              </div>
            </CardContent>
          </Card>

          {/* Platform-specific Hardware Control + Background/Autostart */}
          <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
            {isMac ? (
              /* macOS ONLY: MagSafe 3 & Clamshell No-Sleep Panel */
              <Card>
                <CardHeader>
                  <CardTitle className="flex items-center gap-2">
                    <Laptop className="h-4 w-4 text-emerald-400" />
                    Mac MagSafe 3 & 合盖防休眠
                  </CardTitle>
                  <CardDescription>
                    开启后合盖不断网不休眠，MagSafe 指示灯实时反馈 Agent 状态
                  </CardDescription>
                </CardHeader>
                <CardContent className="space-y-2.5 text-xs">
                  <label className="flex cursor-pointer items-center justify-between rounded-lg border border-zinc-800 bg-zinc-950/60 px-3 py-2.5">
                    <div>
                      <div className="font-medium text-zinc-200">关闭系统合盖休眠</div>
                      <div className="text-[11px] text-zinc-500">
                        退出 App 时自动恢复 pmset disablesleep=0
                      </div>
                    </div>
                    <input
                      type="checkbox"
                      className="h-4 w-4 accent-emerald-500"
                      checked={snapshot?.preventClamshellSleep ?? true}
                      onChange={(e) =>
                        window.api.setOptions({ preventClamshellSleep: e.target.checked })
                      }
                    />
                  </label>

                  <label className="flex cursor-pointer items-center justify-between rounded-lg border border-zinc-800 bg-zinc-950/60 px-3 py-2.5">
                    <div>
                      <div className="font-medium text-zinc-200">仅合盖后接管 MagSafe 灯</div>
                      <div className="text-[11px] text-zinc-500">
                        开盖保持原生充电灯（上方「实时试灯」开盖也可直接预览）
                      </div>
                    </div>
                    <input
                      type="checkbox"
                      className="h-4 w-4 accent-emerald-500"
                      checked={snapshot?.lidOnly ?? true}
                      onChange={(e) => window.api.setOptions({ lidOnly: e.target.checked })}
                    />
                  </label>

                  {snapshot?.hasMacPrivilege ? (
                    <div className="flex items-center justify-between rounded-lg border border-emerald-500/30 bg-emerald-500/10 px-3 py-2 text-emerald-300">
                      <span className="flex items-center gap-1.5">
                        <CheckCircle2 className="h-3.5 w-3.5 shrink-0" />
                        已授予 SMC & pmset 免密权限
                      </span>
                      <span className="font-mono text-[10px] text-emerald-400/80">
                        {snapshot.sleepDisabledActual ? '防休眠生效中' : '休眠正常'}
                      </span>
                    </div>
                  ) : (
                    <Button
                      size="sm"
                      variant="outline"
                      className="w-full"
                      disabled={busyId === 'priv'}
                      onClick={handleSetupPrivilege}
                    >
                      <Zap className="h-3.5 w-3.5 text-amber-400" />
                      {busyId === 'priv' ? '等待系统授权...' : '一键授予 Mac 硬件免密权限'}
                    </Button>
                  )}
                </CardContent>
              </Card>
            ) : (
              /* Windows ONLY: Win11 Dynamic Lighting Priority Panel */
              <Card>
                <CardHeader className="flex flex-row items-start justify-between gap-2">
                  <div>
                    <CardTitle className="flex items-center gap-2">
                      <Keyboard className="h-4 w-4 text-indigo-400" />
                      Win11 动态光效 · 光源优先级
                    </CardTitle>
                    <CardDescription>
                      自定义外设灯源、主机光源、自定义灯源的接管顺序
                    </CardDescription>
                  </div>
                  <Button
                    size="sm"
                    variant="outline"
                    onClick={() => window.api.openWinLightingSettings()}
                  >
                    <ExternalLink className="h-3.5 w-3.5" />
                    系统光效设置
                  </Button>
                </CardHeader>
                <CardContent className="space-y-2.5 text-xs">
                  {priorityList.map((group, idx) => {
                    const gMeta = GROUP_META[group]
                    const enabled = enabledGroups.includes(group)
                    const devCount = (snapshot?.winDevices ?? []).filter(
                      (d) => d.group === group
                    ).length
                    return (
                      <div
                        key={group}
                        className="flex items-center justify-between gap-2 rounded-lg border border-zinc-800 bg-zinc-950/60 px-3 py-2"
                      >
                        <div className="flex items-center gap-2.5">
                          <span className="flex h-5 w-5 items-center justify-center rounded-full bg-zinc-800 font-mono text-[11px] font-semibold text-zinc-300">
                            {idx + 1}
                          </span>
                          <input
                            type="checkbox"
                            className="h-4 w-4 accent-indigo-500"
                            checked={enabled}
                            onChange={() => toggleGroupEnabled(group)}
                          />
                          <div>
                            <div className="flex items-center gap-1.5 font-medium text-zinc-200">
                              {gMeta.label}
                              {devCount > 0 && <Badge variant="success">{devCount} 设备</Badge>}
                            </div>
                            <div className="text-[11px] text-zinc-500">{gMeta.desc}</div>
                          </div>
                        </div>

                        <div className="flex items-center gap-1">
                          <Button
                            size="sm"
                            variant="ghost"
                            className="h-7 w-7 p-0"
                            disabled={idx === 0}
                            onClick={() => movePriority(idx, -1)}
                          >
                            <ArrowUp className="h-3.5 w-3.5" />
                          </Button>
                          <Button
                            size="sm"
                            variant="ghost"
                            className="h-7 w-7 p-0"
                            disabled={idx === priorityList.length - 1}
                            onClick={() => movePriority(idx, 1)}
                          >
                            <ArrowDown className="h-3.5 w-3.5" />
                          </Button>
                        </div>
                      </div>
                    )
                  })}

                  <label className="flex cursor-pointer items-center justify-between rounded-lg border border-zinc-800/70 bg-zinc-950/40 px-3 py-2">
                    <div>
                      <div className="font-medium text-zinc-300">同步驱动全部已启用分组</div>
                      <div className="text-[11px] text-zinc-500">
                        关闭后仅驱动最高优先级且在线的单一光源组
                      </div>
                    </div>
                    <input
                      type="checkbox"
                      className="h-4 w-4 accent-indigo-500"
                      checked={snapshot?.applyAllEnabled ?? true}
                      onChange={(e) =>
                        window.api.setOptions({ applyAllEnabled: e.target.checked })
                      }
                    />
                  </label>
                </CardContent>
              </Card>
            )}

            {/* Common Background & Autostart Card */}
            <Card>
              <CardHeader>
                <CardTitle className="flex items-center gap-2">
                  <Sliders className="h-4 w-4 text-emerald-400" />
                  后台常驻与开机自启
                </CardTitle>
                <CardDescription>配置一次即可无感运行，退出时自动恢复系统默认</CardDescription>
              </CardHeader>
              <CardContent className="space-y-2.5 text-xs">
                <label className="flex cursor-pointer items-center justify-between rounded-lg border border-zinc-800 bg-zinc-950/60 px-3 py-2.5">
                  <div>
                    <div className="font-medium text-zinc-200">开机自动后台启动</div>
                    <div className="text-[11px] text-zinc-500">
                      开机静默驻留顶部菜单栏 / 系统托盘，自动接管光源
                    </div>
                  </div>
                  <input
                    type="checkbox"
                    className="h-4 w-4 accent-emerald-500"
                    checked={snapshot?.autoStart ?? false}
                    onChange={(e) => window.api.setOptions({ autoStart: e.target.checked })}
                  />
                </label>

                <label className="flex cursor-pointer items-center justify-between rounded-lg border border-zinc-800 bg-zinc-950/60 px-3 py-2.5">
                  <div>
                    <div className="font-medium text-zinc-200">关闭窗口最小化到托盘</div>
                    <div className="text-[11px] text-zinc-500">
                      点关闭按钮不中断接管，在托盘右键可完全退出
                    </div>
                  </div>
                  <input
                    type="checkbox"
                    className="h-4 w-4 accent-emerald-500"
                    checked={snapshot?.minimizeToTray ?? true}
                    onChange={(e) =>
                      window.api.setOptions({ minimizeToTray: e.target.checked })
                    }
                  />
                </label>

                {!isMac && (
                  <div className="flex items-center justify-between rounded-lg border border-zinc-800 bg-zinc-950/60 px-3 py-2">
                    <span className="flex items-center gap-2 text-zinc-300">
                      <ShieldCheck className="h-4 w-4 text-emerald-400" />
                      Win11 LampArray 驱动：
                      {snapshot?.winSidecarAvailable ? '已就绪' : '未找到 Sidecar'}
                    </span>
                    <span className="text-[11px] text-zinc-500">请在系统设置中置顶后台控制</span>
                  </div>
                )}
              </CardContent>
            </Card>
          </div>

          {/* Mainstream Agents One-Click Hub */}
          <Card>
            <CardHeader className="flex flex-row flex-wrap items-center justify-between gap-3">
              <div>
                <CardTitle className="flex items-center gap-2 text-base">
                  <Plug className="h-4 w-4 text-indigo-400" />
                  主流 Coding Agent 一键接入
                </CardTitle>
                <CardDescription>
                  使用系统原生脚本引擎（Mac 用 /usr/bin/python3，Win 用 PowerShell），不依赖 Node PATH，零阻塞稳定触发
                </CardDescription>
              </div>
              <Button size="sm" onClick={handleInstallAll} disabled={busyId === 'all'}>
                <Sparkles className="h-3.5 w-3.5" />
                {busyId === 'all' ? '接入中...' : '一键接入全部主流 Agent'}
              </Button>
            </CardHeader>
            <CardContent className="space-y-3">
              <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
                {agents.map((agent) => (
                  <div
                    key={agent.id}
                    className="flex flex-col justify-between gap-3 rounded-xl border border-zinc-800/90 bg-zinc-950/60 p-4"
                  >
                    <div className="space-y-1.5">
                      <div className="flex items-center justify-between gap-2">
                        <span className="text-sm font-semibold text-zinc-100">{agent.name}</span>
                        <div className="flex items-center gap-1.5">
                          {agent.detected && <Badge variant="default">已检测到</Badge>}
                          <Badge variant={agent.installed ? 'success' : 'default'}>
                            {agent.installed ? '已接入' : '未接入'}
                          </Badge>
                        </div>
                      </div>
                      <p className="text-xs text-zinc-400">{agent.description}</p>
                      <div className="flex flex-wrap gap-1 pt-0.5">
                        {agent.events.map((ev) => (
                          <span
                            key={ev}
                            className="rounded bg-zinc-900 px-1.5 py-0.5 font-mono text-[10px] text-zinc-400"
                          >
                            {ev}
                          </span>
                        ))}
                      </div>
                    </div>

                    <div className="flex items-center justify-between gap-2 border-t border-zinc-800/70 pt-2.5">
                      <span
                        className="truncate font-mono text-[10px] text-zinc-500"
                        title={agent.configPath}
                      >
                        {agent.configPath}
                      </span>
                      <div className="flex shrink-0 items-center gap-1.5">
                        {agent.installed ? (
                          <Button
                            size="sm"
                            variant="ghost"
                            disabled={busyId === agent.id}
                            onClick={() => handleUninstallAgent(agent.id)}
                          >
                            <Trash2 className="h-3.5 w-3.5" />
                            移除
                          </Button>
                        ) : (
                          <Button
                            size="sm"
                            variant="secondary"
                            disabled={busyId === agent.id}
                            onClick={() => handleInstallAgent(agent.id)}
                          >
                            一键接入
                          </Button>
                        )}
                      </div>
                    </div>
                  </div>
                ))}
              </div>

              <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-dashed border-zinc-800 bg-zinc-950/40 px-4 py-3">
                <div className="flex items-center gap-2.5 text-xs">
                  <Terminal className="h-4 w-4 text-zinc-400" />
                  <span className="text-zinc-300">通用 Webhook / 脚本接入：</span>
                  <code className="rounded bg-zinc-900 px-2 py-0.5 font-mono text-indigo-300">
                    curl -s http://127.0.0.1:{snapshot?.serverPort ?? 4789}/state/working
                  </code>
                </div>
                <Button size="sm" variant="outline" onClick={copySnippet}>
                  <Copy className="h-3.5 w-3.5" />
                  复制命令
                </Button>
              </div>
            </CardContent>
          </Card>

          {/* Live Event Stream */}
          <Card>
            <CardHeader>
              <CardTitle>实时状态事件流</CardTitle>
              <CardDescription>
                多 Agent 并发优先级：报错 &gt; 等待决策 &gt; 运行中 &gt; 已完成 &gt; 空闲
              </CardDescription>
            </CardHeader>
            <CardContent>
              {!snapshot?.logs.length ? (
                <div className="rounded-lg border border-zinc-800/80 bg-zinc-950/50 py-6 text-center text-xs text-zinc-500">
                  暂无事件，点击上方「实时试灯」或运行已接入的 Agent 即可实时看到状态上报
                </div>
              ) : (
                <div className="max-h-40 space-y-1.5 overflow-y-auto font-mono text-xs">
                  {snapshot.logs.map((log) => (
                    <div
                      key={log.id}
                      className="flex items-center justify-between rounded-md bg-zinc-950/70 px-3 py-1.5"
                    >
                      <div className="flex items-center gap-2.5">
                        <span className="text-zinc-500">
                          {new Date(log.timestamp).toLocaleTimeString()}
                        </span>
                        <span className="font-semibold text-indigo-300">{log.agent}</span>
                        <span
                          className={`rounded border px-1.5 py-0.2 text-[10px] ${STATE_META[log.state].badgeClass}`}
                        >
                          {log.state}
                        </span>
                        {log.detail && <span className="text-zinc-400">{log.detail}</span>}
                      </div>
                      <span className="max-w-44 truncate text-[10px] text-zinc-600">
                        {log.sessionId}
                      </span>
                    </div>
                  ))}
                </div>
              )}
            </CardContent>
          </Card>
        </div>
      </main>
    </div>
  )
}

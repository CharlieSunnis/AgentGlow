import AppKit
import Combine
import ServiceManagement
import SwiftUI

// MARK: - Unified Multi-Agent View Model

enum AgentRowKind {
    case hookIntegration(installed: Bool, detected: Bool)
    case workbuddyDesktop(enabled: Bool, detected: Bool)
    case dynamicExternal
}

struct AgentRowModel: Identifiable {
    let id: String
    let name: String
    let kind: AgentRowKind
    let activeState: AgentLightState
    let sessionCount: Int
    let lastUpdatedAt: Date?
    let detail: String
    let project: String
    var children: [AgentRowModel] = []

    var isActive: Bool { activeState != .idle }

    var anyActive: Bool {
        isActive || children.contains(where: { $0.isActive })
    }

    var effectivePriority: Int {
        children.reduce(activeState.priority) { max($0, $1.activeState.priority) }
    }

    var newestActivityDate: Date {
        children.reduce(lastUpdatedAt ?? .distantPast) { max($0, $1.lastUpdatedAt ?? .distantPast) }
    }

    var anyConnected: Bool {
        isConnected || children.contains(where: { $0.isConnected })
    }

    var groupHighlightColor: Color {
        var best: AgentRowModel = self
        for c in children where c.activeState.priority > best.activeState.priority {
            best = c
        }
        return best.statusColor
    }

    var isPrimary: Bool {
        if isActive { return true }
        switch kind {
        case .hookIntegration(let installed, let detected):
            return installed || detected
        case .workbuddyDesktop(let enabled, let detected):
            return enabled || detected
        case .dynamicExternal:
            return true
        }
    }

    var isConnected: Bool {
        switch kind {
        case .hookIntegration(let installed, _): return installed
        case .workbuddyDesktop(let enabled, _): return enabled
        case .dynamicExternal: return true
        }
    }

    func statusText(now: Date) -> String {
        if isActive {
            let ageStr = formattedAge(now: now)
            switch activeState {
            case .working:
                let label = L10n.tr("运行中", "Working")
                return ageStr.isEmpty ? label : "\(label) · \(ageStr)"
            case .waiting:
                let label = L10n.tr("等待决策", "Needs Input")
                return ageStr.isEmpty ? label : "\(label) · \(ageStr)"
            case .done:
                return L10n.tr("已完成", "Completed")
            case .error:
                return L10n.tr("异常", "Error")
            case .stalled:
                let label = L10n.tr("疑似卡住", "Stalled")
                return ageStr.isEmpty ? label : "\(label) · \(ageStr)"
            case .idle:
                return L10n.tr("空闲", "Idle")
            }
        }
        switch kind {
        case .hookIntegration(let installed, let detected):
            if installed { return L10n.tr("空闲", "Idle") }
            return detected
                ? L10n.tr("已检测 · 未接入", "Detected · Not connected")
                : L10n.tr("未检测到", "Not detected")
        case .workbuddyDesktop(let enabled, let detected):
            if !detected { return L10n.tr("未检测到", "Not detected") }
            return enabled ? L10n.tr("空闲", "Idle") : L10n.tr("已关闭检测", "Monitoring off")
        case .dynamicExternal:
            return L10n.tr("空闲", "Idle")
        }
    }

    var statusColor: Color {
        if isActive {
            switch activeState {
            case .working:
                return Color(red: 0.16, green: 0.89, blue: 0.36)
            case .waiting:
                return Color(red: 1.00, green: 0.72, blue: 0.16)
            case .done:
                return Color(red: 0.22, green: 0.84, blue: 0.76)
            case .error:
                return Color(red: 1.00, green: 0.36, blue: 0.32)
            case .stalled:
                return Color(red: 1.00, green: 0.54, blue: 0.04)
            case .idle:
                return .secondary
            }
        }
        return isConnected ? Color.secondary : Color.secondary.opacity(0.65)
    }

    private func formattedAge(now: Date) -> String {
        guard let updated = lastUpdatedAt else { return "" }
        let sec = max(0, Int(now.timeIntervalSince(updated)))
        if sec < 3 { return L10n.tr("刚刚", "just now") }
        if sec < 60 { return L10n.tr("\(sec)s 前", "\(sec)s ago") }
        let min = sec / 60
        if min < 60 { return L10n.tr("\(min)m 前", "\(min)m ago") }
        let hr = min / 60
        return L10n.tr("\(hr)h 前", "\(hr)h ago")
    }
}

// MARK: - App Controller

final class AppController: ObservableObject {
    let engine = AgentStateEngine()
    let driver = MagSafeDriver()
    let integrations = AgentIntegrationManager()
    let patternStore = PatternStore.shared
    let patternEditor: PatternEditorController
    let phoneNotifier = NativePhoneNotifier()
    let quiet = QuietModeController()
    let edgeIris = EdgeIrisOverlayController()
    let updateChecker = ReleaseUpdateChecker()
    let server: LocalHookServer
    let workbuddyProbe: WorkBuddyDesktopProbe

    @Published var workbuddyDesktopInstalled: Bool = false
    @Published var workbuddyProbeEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(workbuddyProbeEnabled, forKey: "agentiris.workbuddyProbe")
            if workbuddyProbeEnabled && workbuddyDesktopInstalled {
                workbuddyProbe.start()
            } else {
                workbuddyProbe.stop()
                engine.report(agent: "workbuddy-desktop", state: .idle, sessionId: "desktop")
            }
        }
    }
    @Published var autoStart: Bool = false
    @Published var toastMessage: String?
    @Published var uiNow: Date = Date()
    @Published var hoveredAgentId: String?
    @Published var workbuddyExpanded: Bool = true
    @Published var showingPatternEditor: Bool = false
    @Published var showingPhonePush: Bool = false

    // Two-phase physical MagSafe optical state: fade-out -> switch color -> fade-in
    @Published var visualLedColor: MagSafeColor = .system
    @Published var visualLedOpacity: Double = 0.38
    private var ledTransitionGen: Int = 0
    private var isVisuallyLit: Bool = false
    private var popoverVisible: Bool = false
    private var uiClockTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var didShutdown: Bool = false
    var onStatusTooltipRefresh: (() -> Void)?
    var onRequestClosePopover: (() -> Void)?
    var onRequestQuit: (() -> Void)?

    init() {
        self.patternEditor = PatternEditorController(store: PatternStore.shared, driver: driver)
        self.server = LocalHookServer(engine: engine, port: 4789)
        self.workbuddyProbe = WorkBuddyDesktopProbe(engine: engine)
        self.workbuddyDesktopInstalled = WorkBuddyDesktopProbe.isInstalled()
        if let stored = UserDefaults.standard.object(forKey: "agentiris.workbuddyProbe") as? Bool {
            self.workbuddyProbeEnabled = stored
        }
        if #available(macOS 13.0, *) {
            self.autoStart = SMAppService.mainApp.status == .enabled
        }

        patternStore.onPatternsChanged = { [weak self] nextMap in
            self?.driver.reloadPatterns(nextMap)
        }
        patternEditor.onToast = { [weak self] msg in
            self?.showToast(msg)
        }
        phoneNotifier.onToast = { [weak self] msg in
            self?.showToast(msg)
        }

        driver.$liveLedColor
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] nextColor in
                self?.transitionLed(to: nextColor)
            }
            .store(in: &cancellables)

        driver.$hardwareActive
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.onStatusTooltipRefresh?()
            }
            .store(in: &cancellables)

        engine.$effectiveState
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                let active = state == .working || state == .waiting || state == .error || state == .stalled
                self?.driver.setNoSleepForActiveTask(active)
                self?.onStatusTooltipRefresh?()
            }
            .store(in: &cancellables)

        engine.$sessions
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.uiNow = Date()
                self?.updateUiClockTimer()
                self?.onStatusTooltipRefresh?()
            }
            .store(in: &cancellables)

        engine.onStateChange = { [weak self] state, hasManual in
            guard let self = self else { return }
            self.driver.updateState(state, forcePreview: hasManual)
            self.phoneNotifier.handleStateTransition(
                state: state,
                sessions: self.engine.sessions,
                lidClosed: self.driver.lidClosed,
                suppressedByQuiet: self.quiet.isPushSuppressed
            )
            self.onStatusTooltipRefresh?()
        }

        quiet.onSuppressionChanged = { [weak self] in
            guard let self else { return }
            self.driver.setLedMutedForQuiet(self.quiet.isLedSuppressed)
            self.edgeIris.setSuppressed(self.quiet.isLedSuppressed)
            if self.quiet.isPushSuppressed {
                self.phoneNotifier.handleSuppressionActivated()
            }
            self.onStatusTooltipRefresh?()
        }
        driver.setLedMutedForQuiet(quiet.isLedSuppressed)
        edgeIris.setSuppressed(quiet.isLedSuppressed)

        driver.$lidClosed
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] closed in
                guard let self, closed else { return }
                let st = self.engine.effectiveState
                if st == .waiting || st == .error || st == .stalled {
                    self.phoneNotifier.handleStateTransition(
                        state: st,
                        sessions: self.engine.sessions,
                        lidClosed: true,
                        suppressedByQuiet: self.quiet.isPushSuppressed
                    )
                }
            }
            .store(in: &cancellables)

        driver.onLidOpen = { [weak self] in
            self?.engine.clearDoneSessions()
            self?.phoneNotifier.handleLidOpened()
        }

        driver.onUnpluggedToBattery = { [weak self] in
            self?.showToast(L10n.tr("已切电池供电，合盖休眠已自动恢复防发烫", "Switched to battery — clamshell sleep restored for safety"))
        }

        server.onFailure = { [weak self] msg in
            self?.showToast(msg)
        }

        // If the previous process died without a clean shutdown, disablesleep=1 may
        // still be set system-wide. Recover it on launch instead of leaving the machine awake.
        let defaults = UserDefaults.standard
        let hadPreviousRun = defaults.object(forKey: "agentiris.cleanExit") != nil
        let wasClean = defaults.bool(forKey: "agentiris.cleanExit")
        if hadPreviousRun && !wasClean {
            driver.recoverStaleNoSleep()
            NSLog("[AgentIris] recovered stale SleepDisabled after unclean exit")
        }
        defaults.set(false, forKey: "agentiris.cleanExit")

        server.start()
        driver.start()
        if workbuddyProbeEnabled && workbuddyDesktopInstalled { workbuddyProbe.start() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.driver.armStartupNoSleepFallback()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            self?.updateChecker.checkIfDue()
        }
    }

    func refreshAllDetected(clearIcons: Bool = false) {
        if clearIcons {
            AgentVisualCatalog.invalidateCache()
        }
        quiet.recompute()
        driver.refreshPrivilegeAndSleepStatus()
        phoneNotifier.refreshAuthStatus()
        integrations.refresh()
        updateChecker.checkIfDue()
        let wb = WorkBuddyDesktopProbe.isInstalled()
        if wb != workbuddyDesktopInstalled {
            workbuddyDesktopInstalled = wb
            if wb && workbuddyProbeEnabled {
                workbuddyProbe.start()
            }
        }
        if !engine.sessions.isEmpty {
            uiNow = Date()
        }
    }

    func setPopoverVisible(_ visible: Bool) {
        popoverVisible = visible
        if visible {
            if !engine.sessions.isEmpty {
                uiNow = Date()
            }
        } else {
            hoveredAgentId = nil
            if showingPatternEditor {
                closePatternEditor()
            }
            if showingPhonePush {
                showingPhonePush = false
            }
        }
        updateUiClockTimer()
    }

    func openPatternEditor() {
        showingPhonePush = false
        showingPatternEditor = true
        patternEditor.open()
    }

    func closePatternEditor() {
        patternEditor.close()
        showingPatternEditor = false
    }

    func openPhonePush() {
        if showingPatternEditor {
            closePatternEditor()
        }
        phoneNotifier.refreshAuthStatus()
        showingPhonePush = true
    }

    func closePhonePush() {
        showingPhonePush = false
    }

    func launchAgent(_ row: AgentRowModel) {
        AgentVisualCatalog.launch(agentId: row.id) { [weak self] ok, err in
            guard let self else { return }
            if ok {
                self.onRequestClosePopover?()
            } else if let err {
                self.showToast(err)
            }
        }
    }

    private func updateUiClockTimer() {
        let shouldTick = popoverVisible && !engine.sessions.isEmpty
        if !shouldTick {
            uiClockTimer?.invalidate()
            uiClockTimer = nil
            return
        }
        guard uiClockTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.uiNow = Date()
        }
        uiClockTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Aggregates only genuinely detected (or currently active) Agents into ordered UI rows.
    func buildAgentRows() -> (rows: [AgentRowModel], activeCount: Int) {
        let grouped = Dictionary(grouping: engine.sessions, by: { $0.agent })
        var builtIds = Set<String>()
        var visible: [AgentRowModel] = []

        func sessionSummary(for agentId: String) -> (AgentLightState, Int, Date?, String, String) {
            guard let list = grouped[agentId], !list.isEmpty else {
                return (.idle, 0, nil, "", "")
            }
            var best = list[0]
            var newest = list[0].updatedAt
            for s in list {
                if s.state.priority > best.state.priority
                    || (s.state.priority == best.state.priority && s.updatedAt > best.updatedAt) {
                    best = s
                }
                if s.updatedAt > newest { newest = s.updatedAt }
            }
            return (best.state, list.count, newest, best.detail, best.project)
        }

        // Prepare WorkBuddy Desktop client row first so it nests cleanly under WorkBuddy Code.
        let wbDesktopId = "workbuddy-desktop"
        builtIds.insert(wbDesktopId)
        let (wbSt, wbCnt, wbUpd, wbDetail, wbProject) = sessionSummary(for: wbDesktopId)
        let wbDesktopRow: AgentRowModel? = (workbuddyDesktopInstalled || wbCnt > 0)
            ? AgentRowModel(
                id: wbDesktopId,
                name: AgentVisualCatalog.displayName(for: wbDesktopId),
                kind: .workbuddyDesktop(enabled: workbuddyProbeEnabled, detected: workbuddyDesktopInstalled),
                activeState: wbSt,
                sessionCount: wbCnt,
                lastUpdatedAt: wbUpd,
                detail: wbDetail,
                project: wbProject
            )
            : nil

        for item in integrations.items {
            builtIds.insert(item.id)
            let (st, cnt, upd, detail, proj) = sessionSummary(for: item.id)
            if item.id == "workbuddy-code" {
                let nested = wbDesktopRow.map { [$0] } ?? []
                guard item.detected || cnt > 0 || !nested.isEmpty else { continue }
                visible.append(AgentRowModel(
                    id: item.id,
                    name: item.name,
                    kind: .hookIntegration(installed: item.installed, detected: item.detected),
                    activeState: st,
                    sessionCount: cnt,
                    lastUpdatedAt: upd,
                    detail: detail,
                    project: proj,
                    children: nested
                ))
            } else {
                guard item.detected || cnt > 0 else { continue }
                visible.append(AgentRowModel(
                    id: item.id,
                    name: item.name,
                    kind: .hookIntegration(installed: item.installed, detected: item.detected),
                    activeState: st,
                    sessionCount: cnt,
                    lastUpdatedAt: upd,
                    detail: detail,
                    project: proj
                ))
            }
        }

        // Any ad-hoc / custom HTTP webhook or manual preview sessions
        for (agentId, _) in grouped where !builtIds.contains(agentId) {
            let (st, cnt, upd, detail, proj) = sessionSummary(for: agentId)
            visible.append(AgentRowModel(
                id: agentId,
                name: AgentVisualCatalog.displayName(for: agentId),
                kind: .dynamicExternal,
                activeState: st,
                sessionCount: cnt,
                lastUpdatedAt: upd,
                detail: detail,
                project: proj
            ))
        }

        let sorted = visible.sorted { a, b in
            if a.effectivePriority != b.effectivePriority {
                return a.effectivePriority > b.effectivePriority
            }
            if a.anyActive && b.anyActive {
                return a.newestActivityDate > b.newestActivityDate
            }
            if a.anyConnected != b.anyConnected {
                return a.anyConnected && !b.anyConnected
            }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }

        let activeCount = sorted.reduce(0) { sum, row in
            sum + (row.isActive ? 1 : 0) + row.children.filter { $0.isActive }.count
        }
        return (sorted, activeCount)
    }

    /// Mimics real Apple MagSafe 3 hardware: always fades out to dark (preserving the
    /// current LED color during fade-out) before switching color and fading back in.
    private func transitionLed(to next: MagSafeColor) {
        if next == .system && visualLedColor == .system && !isVisuallyLit {
            return
        }

        ledTransitionGen += 1
        let gen = ledTransitionGen

        if next == .off {
            isVisuallyLit = false
            // Keep visualLedColor unchanged so emerald/amber smoothly breathes down to dark.
            withAnimation(.easeOut(duration: MagSafeOptics.fadeOutToDark)) {
                visualLedOpacity = 0.0
            }
            return
        }

        let targetOpacity = (next == .system) ? 0.38 : 1.0
        let needsTwoPhase = isVisuallyLit && visualLedColor != next

        if needsTwoPhase {
            isVisuallyLit = false
            withAnimation(.easeOut(duration: MagSafeOptics.twoPhaseFadeOut)) {
                visualLedOpacity = 0.0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + MagSafeOptics.twoPhaseSwitchDelay) { [weak self] in
                guard let self = self, gen == self.ledTransitionGen else { return }
                self.visualLedColor = next
                self.isVisuallyLit = (next != .system)
                withAnimation(.easeIn(duration: MagSafeOptics.fadeInFromDark)) {
                    self.visualLedOpacity = targetOpacity
                }
            }
        } else {
            visualLedColor = next
            isVisuallyLit = (next != .system)
            withAnimation(.easeIn(duration: MagSafeOptics.fadeInFromDark)) {
                visualLedOpacity = targetOpacity
            }
        }
    }

    func setAutoStart(_ enabled: Bool) {
        if driver.isRunningFromDiskImage {
            showToast(L10n.tr("请先将 AgentIris 拖入「应用程序」文件夹", "Move AgentIris to Applications first"))
            return
        }
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                autoStart = SMAppService.mainApp.status == .enabled
                showToast(autoStart
                    ? L10n.tr("已开启开机自启", "Launch at login enabled")
                    : L10n.tr("已关闭开机自启", "Launch at login disabled"))
            } catch {
                showToast(L10n.tr("请先将应用移至「应用程序」", "Please move the app to Applications"))
                autoStart = SMAppService.mainApp.status == .enabled
            }
        }
    }

    func showToast(_ msg: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.toastMessage = msg
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
                if self?.toastMessage == msg {
                    self?.toastMessage = nil
                }
            }
        }
    }

    func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        patternEditor.close()
        quiet.stop()
        edgeIris.stop()
        uiClockTimer?.invalidate()
        uiClockTimer = nil
        driver.shutdownSync()
        server.stop()
        workbuddyProbe.stop()
        UserDefaults.standard.set(true, forKey: "agentiris.cleanExit")
    }
}

// MARK: - Apple Liquid Glass Modifiers

struct LiquidGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 15

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                )
        }
    }
}

struct LiquidGlassPillModifier: ViewModifier {
    var tint: Color?

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if let tint = tint {
                content.glassEffect(.regular.tint(tint.opacity(0.28)).interactive(), in: .capsule)
            } else {
                content.glassEffect(.regular.interactive(), in: .capsule)
            }
        } else {
            content
                .background(
                    Capsule().fill((tint ?? Color.primary).opacity(tint == nil ? 0.08 : 0.22))
                )
        }
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 15) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius))
    }

    func liquidGlassPill(tint: Color? = nil) -> some View {
        modifier(LiquidGlassPillModifier(tint: tint))
    }
}

// MARK: - Menu Bar Popover UI

struct PopoverContentView: View {
    @ObservedObject var app: AppController
    @ObservedObject var engine: AgentStateEngine
    @ObservedObject var driver: MagSafeDriver
    @ObservedObject var integrations: AgentIntegrationManager
    @ObservedObject var patternEditor: PatternEditorController
    @ObservedObject var phoneNotifier: NativePhoneNotifier
    @ObservedObject var quiet: QuietModeController
    @ObservedObject var edgeIris: EdgeIrisOverlayController
    @ObservedObject var updateChecker: ReleaseUpdateChecker
    @ObservedObject var l10n: L10n = L10n.shared

    var body: some View {
        let _ = l10n.preference

        Group {
            if app.showingPatternEditor {
                PatternEditorView(
                    editor: patternEditor,
                    store: app.patternStore,
                    driver: driver,
                    onBack: { app.closePatternEditor() }
                )
            } else if app.showingPhonePush {
                PhonePushView(
                    notifier: phoneNotifier,
                    quiet: quiet,
                    onBack: { app.closePhonePush() }
                )
            } else {
                let model = app.buildAgentRows()
                VStack(alignment: .leading, spacing: 11) {
                    if driver.isRunningFromDiskImage {
                        warningBanner(L10n.tr(
                            "请先将 AgentIris 拖入「应用程序」文件夹后再运行",
                            "Move AgentIris to Applications before running"
                        ))
                    }
                    if let hwErr = driver.hardwareError {
                        warningBanner(hwErr)
                    }

                    heroCard(activeCount: model.activeCount)
                    agentsMonitorCard(rows: model.rows)
                    settingsCard
                    footerBar
                }
            }
        }
        .padding(14)
        .frame(width: 380, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            if let toast = app.toastMessage {
                Text(toast)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlassPill(tint: .green)
                    .padding(.top, 14)
                    .padding(.trailing, 14)
                    .transition(.opacity)
            }
        }
        .background(ambientBackdrop)
        .preferredColorScheme(.dark)
    }

    private var ambientBackdrop: some View {
        let activeColor = app.showingPatternEditor ? patternEditor.previewLedColor : app.visualLedColor
        let activeOpacity = app.showingPatternEditor ? patternEditor.previewLedOpacity : app.visualLedOpacity

        return ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.045, green: 0.050, blue: 0.062).opacity(0.72),
                    Color(red: 0.025, green: 0.028, blue: 0.036).opacity(0.82)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [
                    magsafePrimaryColor(for: activeColor)
                        .opacity(activeColor == .system ? 0.04 : 0.22 * activeOpacity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.16, y: 0.10),
                startRadius: 8,
                endRadius: 260
            )
        }
    }

    private func warningBanner(_ message: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .liquidGlassCard(cornerRadius: 12)
    }

    private func heroCard(activeCount: Int) -> some View {
        HStack(spacing: 12) {
            let primary = magsafePrimaryColor(for: app.visualLedColor)
            let opacity = app.visualLedOpacity

            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.13), Color(white: 0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 46, height: 46)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )

                Circle()
                    .fill(Color(white: 0.13))
                    .frame(width: 13, height: 13)

                Circle()
                    .fill(primary)
                    .frame(width: 30, height: 30)
                    .blur(radius: 10)
                    .opacity(0.62 * opacity)

                Circle()
                    .fill(primary)
                    .frame(width: 13, height: 13)
                    .shadow(color: primary.opacity(0.85 * opacity), radius: 6)
                    .opacity(opacity)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text("AgentIris")
                        .font(.subheadline.weight(.semibold))
                    if let qBadge = quiet.statusBadgeText(now: app.uiNow) {
                        Button(action: {
                            if quiet.isSnoozed {
                                quiet.cancelSnooze()
                                app.showToast(L10n.tr("已恢复灯效与手机推送", "LED & push alerts resumed"))
                            } else {
                                app.openPhonePush()
                            }
                        }) {
                            Text(qBadge)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.indigo)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Color.indigo.opacity(0.18), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(quiet.isSnoozed
                            ? L10n.tr("点击立即恢复提醒", "Click to resume alerts now")
                            : L10n.tr("当前处于勿扰时段，点击调整", "Quiet hours active — click to configure"))
                    }
                    if let newVer = updateChecker.availableVersion {
                        Button(action: {
                            updateChecker.openReleasePage()
                        }) {
                            Text("v\(newVer) ↗")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.teal)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Color.teal.opacity(0.18), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("发现新版本 v\(newVer)，点击前往下载", "New release v\(newVer) available — click to download"))
                    }
                }
                Text(heroSubtitle(activeCount: activeCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(action: {
                if driver.hardwareActive {
                    driver.stop()
                    app.showToast(L10n.tr("已停止接管", "LED control paused"))
                } else if !driver.hasPrivilege {
                    let controller = app
                    driver.setupPrivilege { ok, msg in
                        if ok {
                            controller.driver.start()
                            controller.showToast(L10n.tr("授权成功，已开启接管", "Authorized and enabled"))
                        } else {
                            controller.showToast(msg)
                        }
                    }
                } else {
                    driver.start()
                    app.showToast(L10n.tr("已开启接管", "LED control enabled"))
                }
            }) {
                Label(
                    driver.hardwareActive ? L10n.tr("已开启", "Active") : L10n.tr("开启", "Enable"),
                    systemImage: "power"
                )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .liquidGlassPill(tint: driver.hardwareActive ? .green : .secondary)
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private func heroSubtitle(activeCount: Int) -> String {
        guard driver.hardwareActive else { return L10n.tr("已暂停", "Paused") }
        guard driver.hasPrivilege else { return L10n.tr("未授权 · 指示灯不可用", "Unauthorized · LED unavailable") }
        if activeCount > 0 {
            return L10n.tr(
                "\(engine.effectiveState.displayName) · \(activeCount) 个活跃",
                "\(engine.effectiveState.displayName) · \(activeCount) active"
            )
        }
        return engine.effectiveState.displayName
    }

    private func agentsMonitorCard(rows: [AgentRowModel]) -> some View {
        let visibleRowCount = rows.reduce(0) { $0 + 1 + (($1.children.isEmpty || !app.workbuddyExpanded) ? 0 : $1.children.count) }
        let needsScroll = visibleRowCount > 5
        let hasDetectedHookAgents = integrations.items.contains { $0.detected }

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(L10n.tr("已检测 Agent", "Detected Agents"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: {
                    app.refreshAllDetected(clearIcons: true)
                    app.showToast(L10n.tr("已重新检测本机 Agent", "Rescanned local agents"))
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(5)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("重新检测本机 Agent", "Rescan local agents"))

                if hasDetectedHookAgents {
                    Button(action: {
                        let errors = integrations.installAll()
                        app.showToast(errors.first ?? integrations.lastNotice ?? L10n.tr("已接入全部检测到的 Agent", "Connected all detected agents"))
                    }) {
                        Text(L10n.tr("一键接入", "Connect All"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassPill(tint: .accentColor)
                }
            }

            if rows.isEmpty {
                VStack(spacing: 5) {
                    Text(L10n.tr("未检测到已安装的 AI Agent", "No AI Agents Detected"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(L10n.tr(
                        "安装 Antigravity / Claude Code / Cursor 等工具后会自动识别，或通过本地 4789 端口上报",
                        "Install Antigravity, Claude Code, Cursor, etc., or report via localhost:4789"
                    ))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else if needsScroll {
                ScrollView(.vertical, showsIndicators: true) {
                    agentRowsStack(rows)
                }
                .frame(height: 248)
            } else {
                agentRowsStack(rows)
            }

            if !engine.lastCompletion.isEmpty {
                Divider().opacity(0.16)
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle")
                        .font(.caption2)
                        .foregroundStyle(.teal.opacity(0.85))
                    Text(L10n.tr("最近完成：\(engine.lastCompletion)", "Last completed: \(engine.lastCompletion)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private func agentRowsStack(_ rows: [AgentRowModel]) -> some View {
        VStack(spacing: 6) {
            ForEach(rows) { row in
                agentRow(row)
            }
        }
    }

    private func agentRow(_ row: AgentRowModel) -> some View {
        let hasChildren = !row.children.isEmpty
        let isExpanded = hasChildren && app.workbuddyExpanded
        let launchable = AgentVisualCatalog.canLaunch(row.id)
        let hovered = app.hoveredAgentId == row.id && launchable

        // When collapsed, surface the most urgent active child state on the parent row so activity stays visible.
        let collapsedChild = (!isExpanded && !row.isActive) ? row.children.first(where: { $0.isActive }) : nil
        let shownActive = row.isActive || (collapsedChild != nil)
        let shownColor = collapsedChild?.statusColor ?? row.statusColor
        let shownText = collapsedChild?.statusText(now: app.uiNow) ?? row.statusText(now: app.uiNow)
        let cardAccent = row.groupHighlightColor

        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                Button(action: {
                    app.launchAgent(row)
                }) {
                    HStack(spacing: 9) {
                        AgentBrandIconView(agentId: row.id, isActive: shownActive, statusColor: shownColor)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(row.name)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                if row.isActive && !row.project.isEmpty {
                                    Text(row.project)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(Color.white.opacity(0.08), in: Capsule())
                                }
                                if row.sessionCount > 1 {
                                    Text("×\(row.sessionCount)")
                                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.white.opacity(0.08), in: Capsule())
                                }
                                if hovered {
                                    Image(systemName: "arrow.up.forward")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            HStack(spacing: 5) {
                                Circle()
                                    .fill(shownColor)
                                    .frame(width: 6, height: 6)
                                    .shadow(color: shownActive ? shownColor.opacity(0.85) : .clear, radius: 3)
                                Text(shownText)
                                    .font(.caption2.weight(shownActive ? .semibold : .regular))
                                    .foregroundStyle(shownColor)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(launchable ? L10n.tr("点击启动 \(row.name)", "Click to launch \(row.name)") : row.name)

                agentActionControl(row)

                if hasChildren {
                    Button(action: {
                        app.workbuddyExpanded.toggle()
                    }) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(.easeInOut(duration: 0.14), value: isExpanded)
                            .frame(width: 20, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? L10n.tr("收起客户端", "Collapse client") : L10n.tr("展开客户端", "Expand client"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovered ? Color.white.opacity(0.06) : Color.clear)
            )
            .onHover { isOver in
                if isOver {
                    app.hoveredAgentId = row.id
                } else if app.hoveredAgentId == row.id {
                    app.hoveredAgentId = nil
                }
            }

            if isExpanded {
                ForEach(row.children) { child in
                    Divider()
                        .opacity(0.14)
                        .padding(.leading, 40)
                        .padding(.trailing, 8)
                    nestedAgentSubRow(child)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(row.anyActive ? cardAccent.opacity(0.08) : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    row.anyActive ? cardAccent.opacity(0.30) : Color.white.opacity(0.06),
                    lineWidth: 1
                )
        )
    }

    private func nestedAgentSubRow(_ child: AgentRowModel) -> some View {
        let launchable = AgentVisualCatalog.canLaunch(child.id)
        let hovered = app.hoveredAgentId == child.id && launchable

        return HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
                .padding(.leading, 10)

            Button(action: {
                app.launchAgent(child)
            }) {
                HStack(spacing: 8) {
                    AgentBrandIconView(
                        agentId: child.id,
                        isActive: child.isActive,
                        statusColor: child.statusColor,
                        size: 24
                    )

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 4) {
                            Text(child.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            if hovered {
                                Image(systemName: "arrow.up.forward")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        HStack(spacing: 4) {
                            Circle()
                                .fill(child.statusColor)
                                .frame(width: 5.5, height: 5.5)
                                .shadow(color: child.isActive ? child.statusColor.opacity(0.85) : .clear, radius: 2.5)
                            Text(child.statusText(now: app.uiNow))
                                .font(.caption2.weight(child.isActive ? .semibold : .regular))
                                .foregroundStyle(child.statusColor)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(launchable ? L10n.tr("点击启动 \(child.name)", "Click to launch \(child.name)") : child.name)

            agentActionControl(child)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(hovered ? Color.white.opacity(0.06) : Color.clear)
        )
        .onHover { isOver in
            if isOver {
                app.hoveredAgentId = child.id
            } else if app.hoveredAgentId == child.id {
                app.hoveredAgentId = nil
            }
        }
    }

    @ViewBuilder
    private func agentActionControl(_ row: AgentRowModel) -> some View {
        switch row.kind {
        case .hookIntegration(let installed, _):
            Button(action: {
                if installed {
                    integrations.uninstall(id: row.id)
                    app.showToast(integrations.lastNotice ?? L10n.tr("已移除 \(row.name)", "Disconnected \(row.name)"))
                } else {
                    let err = integrations.install(id: row.id)
                    app.showToast(err ?? integrations.lastNotice ?? L10n.tr("已接入 \(row.name)", "Connected \(row.name)"))
                }
            }) {
                Text(installed ? L10n.tr("已接入", "Connected") : L10n.tr("接入", "Connect"))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
            }
            .buttonStyle(.plain)
            .liquidGlassPill(tint: installed ? .green : nil)

        case .workbuddyDesktop:
            Toggle("", isOn: $app.workbuddyProbeEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)

        case .dynamicExternal:
            Button(action: {
                engine.clearAgent(row.id)
            }) {
                Text(L10n.tr("清除", "Clear"))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
            }
            .buttonStyle(.plain)
            .liquidGlassPill(tint: nil)
        }
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(L10n.tr("合盖不休眠", "Prevent Clamshell Sleep"))
                if !driver.onACPower && driver.preventClamshellSleep {
                    Text(L10n.tr("电池供电已暂停", "Paused on battery"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                }
                Spacer()
                Toggle("", isOn: $driver.preventClamshellSleep)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            Divider().opacity(0.18)

            Toggle(L10n.tr("仅合盖时接管指示灯", "LED Only When Lid Closed"), isOn: $driver.lidOnly)
                .toggleStyle(.switch)
                .controlSize(.small)

            Divider().opacity(0.18)

            Toggle(L10n.tr("屏幕顶边微光（外接屏适用）", "Top-Edge Iris Glow"), isOn: $edgeIris.enabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(L10n.tr("在屏幕顶部边缘投射极细呼吸微光，不插 MagSafe 时也能感知状态", "Projects a subtle click-through glow along the top screen edge"))

            Divider().opacity(0.18)

            HStack(spacing: 6) {
                Button(action: {
                    app.openPhonePush()
                }) {
                    HStack(spacing: 5) {
                        Text(L10n.tr("手机推送与勿扰", "Phone Push & Quiet"))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("配置 iCloud 原生手机推送、Webhook/Bark 及夜间勿扰时段", "Configure native iCloud push, Webhook/Bark, and Quiet Hours"))

                Spacer()

                if phoneNotifier.webhookEnabled && phoneNotifier.detectedWebhookProvider.isValid {
                    Text(phoneNotifier.detectedWebhookProvider.label)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                } else if phoneNotifier.enabled {
                    Text("\(phoneNotifier.graceSeconds)s")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }

                Toggle("", isOn: Binding(
                    get: { phoneNotifier.enabled },
                    set: { phoneNotifier.setEnabledWithAuthorization($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            Divider().opacity(0.18)

            Toggle(L10n.tr("开机自启", "Launch at Login"), isOn: Binding(
                get: { app.autoStart },
                set: { app.setAutoStart($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider().opacity(0.18)

            HStack {
                Text(L10n.tr("语言", "Language"))
                Spacer()
                HStack(spacing: 2) {
                    ForEach(AppLanguage.allCases) { lang in
                        let selected = l10n.preference == lang
                        Button(action: {
                            l10n.preference = lang
                        }) {
                            Text(lang.label)
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .primary : .secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    selected ? Color.white.opacity(0.14) : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.05), in: Capsule())
            }

            Divider().opacity(0.18)

            HStack {
                Text(L10n.tr("系统权限", "System Permission"))
                Spacer()
                if driver.hasPrivilege {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text(L10n.tr("已授权", "Authorized"))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                } else {
                    Button(action: {
                        driver.setupPrivilege { _, msg in
                            app.showToast(msg)
                        }
                    }) {
                        Text(L10n.tr("点击授权", "Authorize"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassPill(tint: .orange)
                }
            }
        }
        .font(.callout)
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private var footerBar: some View {
        HStack(spacing: 4) {
            Button(action: {
                engine.clearAll()
                app.showToast(L10n.tr("指示灯已重置", "LED reset"))
            }) {
                Label(L10n.tr("重置灯效", "Reset"), systemImage: "arrow.counterclockwise")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(engine.sessions.isEmpty ? .tertiary : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .disabled(engine.sessions.isEmpty)

            if driver.hasPrivilege {
                Button(action: {
                    driver.removePrivilege { _, msg in
                        app.showToast(msg)
                    }
                }) {
                    Label(L10n.tr("清除授权", "Revoke"), systemImage: "key.slash")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }

            Button(action: {
                app.openPatternEditor()
            }) {
                Label(L10n.tr("自定义灯效", "Patterns"), systemImage: "sparkles")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .help(L10n.tr("自定义闪烁模式与提示灯语", "Customize LED blink patterns"))

            Spacer(minLength: 4)

            Button(action: {
                app.onRequestQuit?()
            }) {
                Label(L10n.tr("退出", "Quit"), systemImage: "power")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)
    }

    private func magsafePrimaryColor(for c: MagSafeColor) -> Color {
        switch c {
        case .green:
            return Color(red: 0.16, green: 0.89, blue: 0.36)
        case .orange:
            return Color(red: 1.00, green: 0.54, blue: 0.04)
        case .off:
            return Color(white: 0.13)
        case .system:
            return Color(white: 0.46)
        }
    }
}

// MARK: - Native Menu Bar Popover Delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let reopenNotification = Notification.Name("com.agentiris.openPopover")

    private var controller: AppController?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var hostingController: NSHostingController<PopoverContentView>?
    private var globalClickMonitor: Any?
    private var lastPopoverCloseAt: Date = .distantPast
    private var reopenObserver: NSObjectProtocol?
    private var sigTermSource: DispatchSourceSignal?
    private var sigIntSource: DispatchSourceSignal?

    private var statusCancellables = Set<AnyCancellable>()
    private var statusFadeTimer: Timer?
    private var statusLitColor: MagSafeColor = .system
    private var statusLitIntensity: CGFloat = 0.0
    private var statusTransitionGen: Int = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleId = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let existing = others.first {
                DistributedNotificationCenter.default().post(name: Self.reopenNotification, object: nil)
                existing.activate()
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()

        let ctrl = AppController()
        controller = ctrl
        ctrl.onStatusTooltipRefresh = { [weak self] in
            DispatchQueue.main.async {
                self?.statusItem?.button?.toolTip = self?.toolTipText()
            }
        }
        ctrl.onRequestClosePopover = { [weak self] in
            self?.closePopover()
        }
        ctrl.onRequestQuit = { [weak self] in
            self?.quitApp()
        }

        installSignalHandlers()
        setupMenuBarAndPopover()

        reopenObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.reopenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.showPopover()
        }

        let launchedHidden = CommandLine.arguments.contains("--hidden")
        if !launchedHidden {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.showPopover()
            }
            ctrl.driver.promptPrivilegeIfNeeded { _, msg in
                ctrl.showToast(msg)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanupMonitors()
        controller?.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return true
    }

    func popoverDidClose(_ notification: Notification) {
        lastPopoverCloseAt = Date()
        removeGlobalClickMonitor()
        controller?.setPopoverVisible(false)
    }

    private func installSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { [weak self] in
            self?.cleanupMonitors()
            self?.controller?.shutdown()
            exit(0)
        }
        termSrc.resume()
        sigTermSource = termSrc

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { [weak self] in
            self?.cleanupMonitors()
            self?.controller?.shutdown()
            exit(0)
        }
        intSrc.resume()
        sigIntSource = intSrc
    }

    /// Enables native ⌘W (close popover) and ⌘Q (quit cleanly) shortcuts in accessory mode
    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        let closeItem = NSMenuItem(title: L10n.tr("关闭面板", "Close Panel"), action: #selector(closePopover), keyEquivalent: "w")
        closeItem.target = self
        appMenu.addItem(closeItem)
        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.tr("退出 AgentIris", "Quit AgentIris"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBarAndPopover() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        drawStatusBarIcon()

        guard let controller = controller else { return }

        let view = PopoverContentView(
            app: controller,
            engine: controller.engine,
            driver: controller.driver,
            integrations: controller.integrations,
            patternEditor: controller.patternEditor,
            phoneNotifier: controller.phoneNotifier,
            quiet: controller.quiet,
            edgeIris: controller.edgeIris,
            updateChecker: controller.updateChecker
        )
        let hosting = NSHostingController(rootView: view)
        // Prevent NSPopover's dynamic 13pt arrow safe-area inset from shifting SwiftUI layout on open.
        hosting.safeAreaRegions = []
        hosting.sizingOptions = [.preferredContentSize]
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor(srgbRed: 0.035, green: 0.039, blue: 0.049, alpha: 0.88).cgColor
        hostingController = hosting

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.appearance = NSAppearance(named: .darkAqua)
        pop.contentViewController = hosting
        pop.delegate = self

        let initialFit = hosting.sizeThatFits(in: NSSize(width: 380, height: 1200))
        pop.contentSize = NSSize(width: 380, height: ceil(initialFit.height))
        popover = pop

        // Status bar dot mirrors the exact two-phase MagSafe optical fade as the popover orb.
        controller.driver.$liveLedColor
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] color in
                self?.fadeStatusBarIcon(to: color)
            }
            .store(in: &statusCancellables)

        L10n.shared.$preference
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.setupMainMenu()
                self?.statusItem?.button?.toolTip = self?.toolTipText()
            }
            .store(in: &statusCancellables)
    }

    @objc private func togglePopover(_ sender: Any?) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showQuickContextMenu()
            return
        }
        if let pop = popover, pop.isShown {
            closePopover()
        } else {
            if Date().timeIntervalSince(lastPopoverCloseAt) < 0.20 {
                return
            }
            showPopover()
        }
    }

    private func showQuickContextMenu() {
        guard let item = statusItem, let controller = controller else { return }
        closePopover()
        controller.quiet.recompute()

        let menu = NSMenu()

        let headerTitle = toolTipText()
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())

        if controller.quiet.isSnoozed {
            let rem = controller.quiet.remainingSnoozeMinutes()
            let resumeItem = NSMenuItem(
                title: L10n.tr("立即恢复提醒（剩余 \(rem) 分钟）", "Resume Alerts Now (\(rem)m left)"),
                action: #selector(ctxCancelSnooze),
                keyEquivalent: ""
            )
            resumeItem.target = self
            menu.addItem(resumeItem)
        } else {
            let snoozeItem = NSMenuItem(
                title: L10n.tr("暂停灯效与推送 30 分钟", "Snooze LED & Push (30m)"),
                action: #selector(ctxSnooze30),
                keyEquivalent: ""
            )
            snoozeItem.target = self
            menu.addItem(snoozeItem)
        }

        let resetItem = NSMenuItem(
            title: L10n.tr("重置指示灯", "Reset LED"),
            action: #selector(ctxResetLed),
            keyEquivalent: ""
        )
        resetItem.target = self
        resetItem.isEnabled = !controller.engine.sessions.isEmpty
        menu.addItem(resetItem)

        menu.addItem(.separator())

        let edgeItem = NSMenuItem(
            title: L10n.tr("屏幕顶边微光", "Top-Edge Iris Glow"),
            action: #selector(ctxToggleEdgeIris),
            keyEquivalent: ""
        )
        edgeItem.target = self
        edgeItem.state = controller.edgeIris.enabled ? .on : .off
        menu.addItem(edgeItem)

        let pushItem = NSMenuItem(
            title: L10n.tr("原生手机推送（iCloud）", "Native Phone Push (iCloud)"),
            action: #selector(ctxTogglePhonePush),
            keyEquivalent: ""
        )
        pushItem.target = self
        pushItem.state = controller.phoneNotifier.enabled ? .on : .off
        menu.addItem(pushItem)

        let quietItem = NSMenuItem(
            title: L10n.tr("夜间勿扰（\(controller.quiet.scheduleLabel)）", "Quiet Hours (\(controller.quiet.scheduleLabel))"),
            action: #selector(ctxToggleQuietHours),
            keyEquivalent: ""
        )
        quietItem.target = self
        quietItem.state = controller.quiet.quietHoursEnabled ? .on : .off
        menu.addItem(quietItem)

        menu.addItem(.separator())

        let openItem = NSMenuItem(
            title: L10n.tr("打开主面板", "Open Panel"),
            action: #selector(ctxOpenPopover),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let quitItem = NSMenuItem(
            title: L10n.tr("退出 AgentIris", "Quit AgentIris"),
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func ctxSnooze30() {
        controller?.quiet.snooze(minutes: 30)
        controller?.showToast(L10n.tr("已暂停灯效与推送 30 分钟", "Snoozed LED & push for 30 minutes"))
    }

    @objc private func ctxCancelSnooze() {
        controller?.quiet.cancelSnooze()
        controller?.showToast(L10n.tr("已恢复灯效与推送", "LED & push alerts resumed"))
    }

    @objc private func ctxResetLed() {
        controller?.engine.clearAll()
    }

    @objc private func ctxToggleEdgeIris() {
        guard let ctrl = controller else { return }
        ctrl.edgeIris.enabled.toggle()
    }

    @objc private func ctxTogglePhonePush() {
        guard let ctrl = controller else { return }
        ctrl.phoneNotifier.setEnabledWithAuthorization(!ctrl.phoneNotifier.enabled)
    }

    @objc private func ctxToggleQuietHours() {
        guard let ctrl = controller else { return }
        ctrl.quiet.quietHoursEnabled.toggle()
    }

    @objc private func ctxOpenPopover() {
        showPopover()
    }

    private func showPopover() {
        guard let pop = popover, let button = statusItem?.button, let controller = controller else { return }
        controller.refreshAllDetected(clearIcons: false)
        controller.setPopoverVisible(true)

        // Pre-measure exact content height synchronously BEFORE showing to prevent open-time jump.
        if let hosting = hostingController {
            hosting.view.layoutSubtreeIfNeeded()
            let fit = hosting.sizeThatFits(in: NSSize(width: 380, height: 1200))
            let target = NSSize(width: 380, height: ceil(fit.height))
            if abs(pop.contentSize.height - target.height) > 0.5 || abs(pop.contentSize.width - target.width) > 0.5 {
                pop.contentSize = target
            }
        }

        NSApp.activate()
        if !pop.isShown {
            pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        pop.contentViewController?.view.window?.makeKey()
        installGlobalClickMonitor()
    }

    @objc private func closePopover() {
        lastPopoverCloseAt = Date()
        popover?.performClose(nil)
        removeGlobalClickMonitor()
        controller?.setPopoverVisible(false)
    }

    private func installGlobalClickMonitor() {
        removeGlobalClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let pop = self.popover, pop.isShown else { return }
            let clickLoc = NSEvent.mouseLocation
            if let btnFrame = self.statusItem?.button?.window?.frame, btnFrame.contains(clickLoc) {
                return
            }
            self.closePopover()
        }
    }

    private func removeGlobalClickMonitor() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    private func cleanupMonitors() {
        statusFadeTimer?.invalidate()
        statusFadeTimer = nil
        removeGlobalClickMonitor()
        if let obs = reopenObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            reopenObserver = nil
        }
    }

    // MARK: - Two-Phase Menu Bar LED Fade

    private func fadeStatusBarIcon(to next: MagSafeColor) {
        if next == .system && statusLitColor == .system && statusLitIntensity <= 0.01 {
            return
        }

        statusTransitionGen += 1
        let gen = statusTransitionGen

        if next == .off || next == .system {
            animateStatusIntensity(to: 0.0, duration: MagSafeOptics.fadeOutToDark, gen: gen) { [weak self] in
                guard let self, gen == self.statusTransitionGen else { return }
                if next == .system {
                    self.statusLitColor = .system
                }
            }
            return
        }

        let needsTwoPhase = statusLitIntensity > 0.05 && statusLitColor != next
        if needsTwoPhase {
            animateStatusIntensity(to: 0.0, duration: MagSafeOptics.twoPhaseFadeOut, gen: gen) { [weak self] in
                guard let self, gen == self.statusTransitionGen else { return }
                self.statusLitColor = next
                self.animateStatusIntensity(to: 1.0, duration: MagSafeOptics.fadeInFromDark, gen: gen)
            }
        } else {
            statusLitColor = next
            animateStatusIntensity(to: 1.0, duration: MagSafeOptics.fadeInFromDark, gen: gen)
        }
    }

    private func animateStatusIntensity(
        to target: CGFloat,
        duration: TimeInterval,
        gen: Int,
        completion: (() -> Void)? = nil
    ) {
        statusFadeTimer?.invalidate()
        statusFadeTimer = nil

        let start = statusLitIntensity
        if abs(target - start) < 0.01 {
            statusLitIntensity = target
            drawStatusBarIcon()
            completion?()
            return
        }

        let totalFrames = max(4, Int(round(duration * 60.0)))
        let interval = duration / Double(totalFrames)
        var frame = 0

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] t in
            guard let self, gen == self.statusTransitionGen else {
                t.invalidate()
                return
            }
            frame += 1
            if frame >= totalFrames {
                t.invalidate()
                self.statusFadeTimer = nil
                self.statusLitIntensity = target
                self.drawStatusBarIcon()
                completion?()
            } else {
                let p = CGFloat(frame) / CGFloat(totalFrames)
                let eased = target > start ? (p * p) : (1.0 - (1.0 - p) * (1.0 - p))
                self.statusLitIntensity = start + (target - start) * eased
                self.drawStatusBarIcon()
            }
        }
        statusFadeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func drawStatusBarIcon() {
        guard let button = statusItem?.button else { return }
        let intensity = max(0.0, min(1.0, statusLitIntensity))
        let litColor: NSColor?
        switch statusLitColor {
        case .green:
            litColor = NSColor(srgbRed: 0.16, green: 0.89, blue: 0.36, alpha: intensity)
        case .orange:
            litColor = NSColor(srgbRed: 1.00, green: 0.54, blue: 0.04, alpha: intensity)
        case .off, .system:
            litColor = nil
        }

        let baseAlpha: CGFloat = 0.42 * (1.0 - intensity * 0.75)
        let baseColor = NSColor.systemGray.withAlphaComponent(baseAlpha)

        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let dotRect = rect.insetBy(dx: 3, dy: 3)
            baseColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            if let lit = litColor, intensity > 0.01 {
                lit.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }
            return true
        }
        img.isTemplate = false
        button.image = img
        button.toolTip = toolTipText()
        controller?.edgeIris.update(color: statusLitColor, intensity: intensity)
    }

    private func toolTipText() -> String {
        guard let controller = controller else { return "AgentIris" }
        let st = controller.engine.effectiveState.displayName
        let n = controller.engine.sessions.count
        var base = n == 0
            ? "AgentIris · \(st)"
            : L10n.tr("AgentIris · \(st) · \(n) 个活跃会话", "AgentIris · \(st) · \(n) active")
        if let q = controller.quiet.statusBadgeText() {
            base += " · \(q)"
        }
        return base
    }

    @objc private func quitApp() {
        closePopover()
        cleanupMonitors()
        controller?.shutdown()
        NSApp.terminate(nil)
    }
}

@main
enum AgentIrisEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

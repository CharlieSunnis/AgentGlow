import AppKit
import ServiceManagement
import SwiftUI

final class AppController: ObservableObject {
    let engine = AgentStateEngine()
    let driver = MagSafeDriver()
    let integrations = AgentIntegrationManager()
    let server: LocalHookServer

    @Published var autoStart: Bool = false
    @Published var toastMessage: String?

    var onMenuRefresh: (() -> Void)?

    init() {
        self.server = LocalHookServer(engine: engine, port: 4789)
        if #available(macOS 13.0, *) {
            self.autoStart = SMAppService.mainApp.status == .enabled
        }

        engine.onStateChange = { [weak self] state, hasManual in
            guard let self = self else { return }
            self.driver.updateState(state, forcePreview: hasManual)
            self.onMenuRefresh?()
        }

        driver.onLidOpen = { [weak self] in
            self?.engine.clearDoneSessions()
        }

        server.start()
        driver.start()
    }

    func setAutoStart(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                autoStart = SMAppService.mainApp.status == .enabled
                showToast(autoStart ? "已开启开机静默自启" : "已关闭开机自启")
            } catch {
                showToast("自启设置需先将 App 拖入「应用程序」文件夹")
                autoStart = SMAppService.mainApp.status == .enabled
            }
            onMenuRefresh?()
        }
    }

    func showToast(_ msg: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.toastMessage = msg
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                if self?.toastMessage == msg {
                    self?.toastMessage = nil
                }
            }
        }
    }

    func shutdown() {
        driver.shutdownSync()
        server.stop()
    }
}

// MARK: - Apple Liquid Glass Design Modifiers (macOS 26+ Native + Graceful Fallback)

private struct LiquidGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
        }
    }
}

private struct LiquidGlassPillModifier: ViewModifier {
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
                    Capsule().fill((tint ?? Color.primary).opacity(tint == nil ? 0.08 : 0.2))
                )
        }
    }
}

private extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 18) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius))
    }

    func liquidGlassPill(tint: Color? = nil) -> some View {
        modifier(LiquidGlassPillModifier(tint: tint))
    }
}

// MARK: - Main SwiftUI View (Apple HIG + Liquid Glass)

struct ContentView: View {
    @ObservedObject var app: AppController
    @ObservedObject var engine: AgentStateEngine
    @ObservedObject var driver: MagSafeDriver
    @ObservedObject var integrations: AgentIntegrationManager

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // Subtle ambient backdrop so Liquid Glass cards refract live LED aura
            ambientBackdrop

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerBar
                    heroCard
                    HStack(alignment: .top, spacing: 14) {
                        macHardwareCard
                        backgroundCard
                    }
                    agentsCard
                    logsCard
                }
                .padding(.horizontal, 22)
                .padding(.top, 38) // Respects transparent macOS titlebar & traffic lights
                .padding(.bottom, 22)
            }

            if let toast = app.toastMessage {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassPill(tint: .green)
                    .padding(.top, 42)
                    .padding(.trailing, 20)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(minWidth: 840, minHeight: 650)
        .preferredColorScheme(.dark)
    }

    private var ambientBackdrop: some View {
        ZStack {
            // Deep Apple Pro obsidian dark canvas
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.045, blue: 0.055),
                    Color(red: 0.025, green: 0.027, blue: 0.032)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [
                    magsafePrimaryColor(for: driver.liveLedColor)
                        .opacity(driver.liveLedColor == .off ? 0.02 : (driver.liveLedColor == .system ? 0.06 : 0.22)),
                    Color.clear
                ],
                center: UnitPoint(x: 0.14, y: 0.18),
                startRadius: 16,
                endRadius: 480
            )
            .animation(.easeInOut(duration: 0.45), value: driver.liveLedColor)
        }
        .ignoresSafeArea()
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.green)
            Text("AgentGlow")
                .font(.title2.weight(.bold))
            Text("Apple Silicon · MagSafe 3")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .liquidGlassPill()

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(driver.hardwareActive ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(driver.hardwareActive ? "后台接管中" : "已暂停")
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .liquidGlassPill(tint: driver.hardwareActive ? .green : nil)

            Text("127.0.0.1:4789")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                // Single-source-of-truth synced Apple MagSafe 3 optical LED jewel
                VStack(spacing: 7) {
                    let isLit = (driver.liveLedColor == .green || driver.liveLedColor == .orange)
                    let primary = magsafePrimaryColor(for: driver.liveLedColor)
                    let core = magsafeCoreColor(for: driver.liveLedColor)

                    ZStack {
                        // Recessed anodized MagSafe 3 connector housing
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(white: 0.12), Color(white: 0.05)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 68, height: 68)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )

                        // Layer 1: Soft outer optical bloom
                        Circle()
                            .fill(primary)
                            .frame(width: 42, height: 42)
                            .blur(radius: 14)
                            .opacity(isLit ? 0.65 : (driver.liveLedColor == .system ? 0.18 : 0.0))

                        // Layer 2: Diffused LED lens body
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [core, primary, primary.opacity(0.75)],
                                    center: .center,
                                    startRadius: 1,
                                    endRadius: 10
                                )
                            )
                            .frame(width: 17, height: 17)
                            .shadow(color: isLit ? primary.opacity(0.85) : .clear, radius: 8)
                            .opacity(driver.liveLedColor == .off ? 0.22 : 1.0)

                        // Layer 3: Subtle incandescent pinhole core
                        Circle()
                            .fill(core)
                            .frame(width: 6, height: 6)
                            .blur(radius: 1.2)
                            .opacity(isLit ? 0.92 : 0.0)
                    }
                    .animation(.easeInOut(duration: 0.26), value: driver.liveLedColor)

                    Text("物理灯同步")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(engine.effectiveState.displayName)
                            .font(.title3.weight(.bold))
                        Text(engine.effectiveState.rawValue.uppercased())
                            .font(.caption2.monospaced().weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(stateTint(engine.effectiveState).opacity(0.22), in: Capsule())
                            .foregroundStyle(stateTint(engine.effectiveState))
                    }
                    Text("当前灯语：\(engine.effectiveState.macRhythm)")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 14) {
                        Label(driver.lidClosed ? "屏幕：已合盖" : "屏幕：已打开", systemImage: "laptopcomputer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label(
                            driver.sleepDisabledActual ? "合盖防休眠：已生效 (SleepDisabled=1)" : "合盖防休眠：未生效",
                            systemImage: driver.sleepDisabledActual ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(driver.sleepDisabledActual ? .green : .orange)
                    }
                }

                Spacer()

                Button(action: {
                    if driver.hardwareActive {
                        driver.stop()
                        app.showToast("已停止接管并恢复合盖休眠与原生充电灯")
                    } else {
                        driver.start()
                        app.showToast("已开启 MagSafe 3 接管与防休眠引擎")
                    }
                    app.onMenuRefresh?()
                }) {
                    Label(
                        driver.hardwareActive ? "停止接管并恢复" : "开启光源接管",
                        systemImage: "power"
                    )
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .liquidGlassPill(tint: driver.hardwareActive ? .secondary : .green)
            }

            Divider().opacity(0.35)

            HStack(spacing: 8) {
                Text("实时试灯：")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach([AgentLightState.working, .waiting, .done, .error], id: \.self) { st in
                    Button(action: {
                        engine.report(agent: "manual", state: st, sessionId: "ui-test", detail: "手动试灯")
                    }) {
                        Text(st.displayName)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassPill(tint: engine.effectiveState == st ? stateTint(st) : nil)
                }

                Spacer()

                Button(action: { engine.clearAll() }) {
                    Label("归还系统灯效", systemImage: "arrow.counterclockwise")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .liquidGlassPill()
            }
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 20)
    }

    private var macHardwareCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Mac MagSafe 3 & 合盖防休眠", systemImage: "bolt.fill")
                .font(.headline)

            Toggle("关闭系统合盖休眠 (pmset disablesleep=1)", isOn: $driver.preventClamshellSleep)
                .font(.callout)
            Toggle("仅合盖后接管 MagSafe 灯（试灯开盖可预览）", isOn: $driver.lidOnly)
                .font(.callout)

            if driver.hasPrivilege {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
                    Text("已授予 SMC & pmset 免密权限")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                    Spacer()
                }
                .padding(10)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Button(action: {
                    driver.setupPrivilege { _, msg in
                        app.showToast(msg)
                    }
                }) {
                    Label("一键授予 Mac 硬件免密权限", systemImage: "key.fill")
                        .font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .liquidGlassPill(tint: .orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 18)
    }

    private var backgroundCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("后台常驻与开机自启", systemImage: "menubar.rectangle")
                .font(.headline)

            Toggle("开机自动静默启动", isOn: Binding(
                get: { app.autoStart },
                set: { app.setAutoStart($0) }
            ))
            .font(.callout)

            Text("关闭主窗口后自动驻留顶部菜单栏，不中断控灯；在菜单栏右键选择「完全退出」时同步恢复合盖休眠与原生充电灯。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 18)
    }

    private var agentsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Label("主流 Coding Agent 一键接入", systemImage: "puzzlepiece.extension.fill")
                        .font(.headline)
                    Text("使用 macOS 原生 /usr/bin/python3 零阻塞上报，无需配置 Node PATH")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: {
                    integrations.installAll()
                    app.showToast("已一键接入全部检测到的主流 Agent！")
                }) {
                    Label("一键接入全部", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .liquidGlassPill(tint: .accentColor)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(integrations.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.name).font(.subheadline.weight(.semibold))
                            Spacer()
                            if item.detected {
                                Text("已检测")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.16), in: Capsule())
                            }
                            Text(item.installed ? "已接入" : "未接入")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((item.installed ? Color.green : Color.gray).opacity(0.2), in: Capsule())
                                .foregroundStyle(item.installed ? .green : .secondary)
                        }
                        Text(item.description)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        HStack {
                            Text(item.events.joined(separator: " · "))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            if item.installed {
                                Button("移除") {
                                    integrations.uninstall(id: item.id)
                                    app.showToast("已移除 \(item.name)")
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                            } else {
                                Button("一键接入") {
                                    integrations.install(id: item.id)
                                    app.showToast("已接入 \(item.name)")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    )
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 18)
    }

    private var logsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("实时状态事件流（优先级：报错 > 等待决策 > 运行中 > 已完成 > 空闲）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if engine.logs.isEmpty {
                Text("暂无事件，点击上方「实时试灯」或运行已接入的 Agent 即可实时看到状态上报")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 4) {
                    ForEach(engine.logs.prefix(8)) { log in
                        HStack {
                            Text(timeStr(log.timestamp))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text(log.agent)
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                            Text(log.state.rawValue)
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(stateTint(log.state).opacity(0.2), in: Capsule())
                                .foregroundStyle(stateTint(log.state))
                            if !log.detail.isEmpty {
                                Text(log.detail).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 18)
    }

    /// Authentic Apple MagSafe 3 calibrated LED primary color
    private func magsafePrimaryColor(for c: MagSafeColor) -> Color {
        switch c {
        case .green:
            return Color(red: 0.16, green: 0.89, blue: 0.36) // Apple MagSafe 3 Emerald
        case .orange:
            return Color(red: 1.00, green: 0.54, blue: 0.04) // Apple MagSafe 3 Deep Amber
        case .off:
            return Color(white: 0.16)
        case .system:
            return Color(white: 0.46)
        }
    }

    /// Incandescent inner core highlight for optical depth
    private func magsafeCoreColor(for c: MagSafeColor) -> Color {
        switch c {
        case .green:
            return Color(red: 0.82, green: 1.00, blue: 0.86)
        case .orange:
            return Color(red: 1.00, green: 0.88, blue: 0.60)
        case .off:
            return Color(white: 0.22)
        case .system:
            return Color(white: 0.62)
        }
    }

    private func stateTint(_ st: AgentLightState) -> Color {
        switch st {
        case .idle: return .gray
        case .working: return .green
        case .waiting: return .orange
        case .done: return .teal
        case .error: return .red
        }
    }

    private func timeStr(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }
}

// MARK: - Native AppKit Delegate (Menu Bar + HIG Window)

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var controller: AppController?
    private var statusItem: NSStatusItem?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: focus existing app instead of spawning a duplicate daemon
        if let bundleId = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let existing = others.first {
                existing.activate(options: [.activateAllWindows])
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)
        let ctrl = AppController()
        controller = ctrl
        ctrl.onMenuRefresh = { [weak self] in
            DispatchQueue.main.async {
                self?.refreshMenuBar()
            }
        }

        setupMenuBar()
        showWindow()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        refreshMenuBar()
    }

    private func refreshMenuBar() {
        guard let controller = controller, let button = statusItem?.button else { return }
        let st = controller.engine.effectiveState
        let dotColor: NSColor
        switch st {
        case .idle: dotColor = .systemGray
        case .working: dotColor = .systemGreen
        case .waiting: dotColor = .systemOrange
        case .done: dotColor = .systemTeal
        case .error: dotColor = .systemRed
        }

        let img = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            dotColor.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
            return true
        }
        img.isTemplate = false
        button.image = img
        button.toolTip = "AgentGlow — \(st.displayName)"

        let menu = NSMenu()
        let statusEntry = NSMenuItem(title: "状态：\(st.displayName)", action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        menu.addItem(statusEntry)
        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "打开 AgentGlow 控制台", action: #selector(showWindow), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let toggleTitle = controller.driver.hardwareActive ? "✓ 已开启接管（点击停止）" : "开启光源接管"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleHardware), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let resetItem = NSMenuItem(title: "归还系统默认灯效", action: #selector(resetState), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "完全退出（恢复休眠与充电灯）", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func showWindow() {
        guard let controller = controller else { return }
        if window == nil {
            let view = ContentView(
                app: controller,
                engine: controller.engine,
                driver: controller.driver,
                integrations: controller.integrations
            )
            let hosting = NSHostingController(rootView: view)
            let win = NSWindow(contentViewController: hosting)
            win.title = "AgentGlow"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.appearance = NSAppearance(named: .darkAqua)
            win.backgroundColor = NSColor(red: 0.04, green: 0.045, blue: 0.055, alpha: 1.0)
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.setContentSize(NSSize(width: 880, height: 700))
            win.center()
            win.delegate = self
            win.isReleasedWhenClosed = false
            self.window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleHardware() {
        guard let controller = controller else { return }
        if controller.driver.hardwareActive {
            controller.driver.stop()
        } else {
            controller.driver.start()
        }
        refreshMenuBar()
    }

    @objc private func resetState() {
        controller?.engine.clearAll()
        refreshMenuBar()
    }

    @objc private func quitApp() {
        controller?.shutdown()
        NSApp.terminate(nil)
    }
}

@main
enum AgentGlowEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

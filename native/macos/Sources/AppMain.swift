import AppKit
import Combine
import ServiceManagement
import SwiftUI

final class AppController: ObservableObject {
    let engine = AgentStateEngine()
    let driver = MagSafeDriver()
    let integrations = AgentIntegrationManager()
    let server: LocalHookServer

    @Published var autoStart: Bool = false
    @Published var toastMessage: String?

    // Two-phase physical MagSafe optical state: fade-out -> switch color -> fade-in
    @Published var visualLedColor: MagSafeColor = .system
    @Published var visualLedOpacity: Double = 0.38

    private var ledTransitionGen: Int = 0
    private var cancellables = Set<AnyCancellable>()
    private var didShutdown: Bool = false
    var onMenuRefresh: (() -> Void)?

    init() {
        self.server = LocalHookServer(engine: engine, port: 4789)
        if #available(macOS 13.0, *) {
            self.autoStart = SMAppService.mainApp.status == .enabled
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
                self?.onMenuRefresh?()
            }
            .store(in: &cancellables)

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

    /// Mimics real Apple MagSafe 3 hardware: always fades out to dark before lighting up in a new color
    private func transitionLed(to next: MagSafeColor) {
        ledTransitionGen += 1
        let gen = ledTransitionGen
        let prev = visualLedColor

        if next == .off {
            withAnimation(.easeOut(duration: 0.18)) {
                visualLedOpacity = 0.0
            }
            return
        }

        let targetOpacity = (next == .system) ? 0.38 : 1.0
        let wasLit = visualLedOpacity > 0.05 && prev != next

        if wasLit {
            withAnimation(.easeOut(duration: 0.11)) {
                visualLedOpacity = 0.0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self = self, gen == self.ledTransitionGen else { return }
                self.visualLedColor = next
                withAnimation(.easeIn(duration: 0.17)) {
                    self.visualLedOpacity = targetOpacity
                }
            }
        } else {
            visualLedColor = next
            withAnimation(.easeIn(duration: 0.20)) {
                visualLedOpacity = targetOpacity
            }
        }
    }

    func setAutoStart(_ enabled: Bool) {
        if driver.isRunningFromDiskImage {
            showToast("请先将 AgentGlow 拖入「应用程序」文件夹")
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
                showToast(autoStart ? "已开启开机自启" : "已关闭开机自启")
            } catch {
                showToast("请先将应用移至「应用程序」")
                autoStart = SMAppService.mainApp.status == .enabled
            }
            onMenuRefresh?()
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
        driver.shutdownSync()
        server.stop()
    }
}

// MARK: - Apple Liquid Glass Modifiers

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
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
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
                    Capsule().fill((tint ?? Color.primary).opacity(tint == nil ? 0.08 : 0.22))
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

// MARK: - Clean Release UI

struct ContentView: View {
    @ObservedObject var app: AppController
    @ObservedObject var engine: AgentStateEngine
    @ObservedObject var driver: MagSafeDriver
    @ObservedObject var integrations: AgentIntegrationManager

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ambientBackdrop

            VStack(alignment: .leading, spacing: 14) {
                if driver.isRunningFromDiskImage {
                    dmgWarningBanner
                }
                heroCard
                settingsCard
                agentsCard
            }
            .padding(.horizontal, 20)
            .padding(.top, 38)
            .padding(.bottom, 20)

            if let toast = app.toastMessage {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassPill(tint: .green)
                    .padding(.top, 40)
                    .padding(.trailing, 20)
                    .transition(.opacity)
            }
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
    }

    private var dmgWarningBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("请先将 AgentGlow 拖入「应用程序」文件夹后再运行")
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 14)
    }

    private var ambientBackdrop: some View {
        ZStack {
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
                    magsafePrimaryColor(for: app.visualLedColor)
                        .opacity(app.visualLedColor == .system ? 0.05 : 0.20 * app.visualLedOpacity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.18, y: 0.18),
                startRadius: 12,
                endRadius: 360
            )
        }
        .ignoresSafeArea()
    }

    private var heroCard: some View {
        HStack(spacing: 16) {
            let primary = magsafePrimaryColor(for: app.visualLedColor)
            let opacity = app.visualLedOpacity

            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.12), Color(white: 0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 56, height: 56)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )

                Circle()
                    .fill(Color(white: 0.13))
                    .frame(width: 14, height: 14)

                Circle()
                    .fill(primary)
                    .frame(width: 34, height: 34)
                    .blur(radius: 12)
                    .opacity(0.62 * opacity)

                Circle()
                    .fill(primary)
                    .frame(width: 14, height: 14)
                    .shadow(color: primary.opacity(0.85 * opacity), radius: 7)
                    .opacity(opacity)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("AgentGlow")
                    .font(.headline.weight(.semibold))
                Text(driver.hardwareActive ? engine.effectiveState.displayName : "已暂停")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: {
                if driver.hardwareActive {
                    driver.stop()
                    app.showToast("已停止接管")
                } else if !driver.hasPrivilege {
                    driver.start()
                    driver.setupPrivilege { _, msg in
                        app.showToast(msg)
                    }
                } else {
                    driver.start()
                    app.showToast("已开启接管")
                }
                app.onMenuRefresh?()
            }) {
                Label(driver.hardwareActive ? "已开启" : "开启", systemImage: "power")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.plain)
            .liquidGlassPill(tint: driver.hardwareActive ? .green : .secondary)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 18)
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Toggle("合盖不休眠", isOn: $driver.preventClamshellSleep)
                .toggleStyle(.switch)
                .controlSize(.small)

            Divider().opacity(0.2)

            Toggle("仅合盖时接管指示灯", isOn: $driver.lidOnly)
                .toggleStyle(.switch)
                .controlSize(.small)

            Divider().opacity(0.2)

            Toggle("开机自启", isOn: Binding(
                get: { app.autoStart },
                set: { app.setAutoStart($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider().opacity(0.2)

            HStack {
                Text("系统权限")
                Spacer()
                if driver.hasPrivilege {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("已授权")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                } else {
                    Button(action: {
                        driver.setupPrivilege { _, msg in
                            app.showToast(msg)
                        }
                    }) {
                        Text("点击授权")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassPill(tint: .orange)
                }
            }
        }
        .font(.callout)
        .padding(16)
        .liquidGlassCard(cornerRadius: 18)
    }

    private var agentsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Agent 接入")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: {
                    integrations.installAll()
                    app.showToast("已接入全部检测到的 Agent")
                }) {
                    Text("一键接入")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .liquidGlassPill(tint: .accentColor)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 8) {
                ForEach(integrations.items) { item in
                    HStack {
                        Text(item.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        Button(action: {
                            if item.installed {
                                integrations.uninstall(id: item.id)
                                app.showToast("已移除 \(item.name)")
                            } else {
                                integrations.install(id: item.id)
                                app.showToast("已接入 \(item.name)")
                            }
                        }) {
                            Text(item.installed ? "已接入" : "接入")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .liquidGlassPill(tint: item.installed ? .green : nil)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                    )
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 18)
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

// MARK: - Native AppKit Delegate (Menu Bar + Signal Safety + HIG Window)

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var controller: AppController?
    private var statusItem: NSStatusItem?
    private var window: NSWindow?
    private var sigTermSource: DispatchSourceSignal?
    private var sigIntSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleId = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let existing = others.first {
                existing.activate()
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()

        let ctrl = AppController()
        controller = ctrl
        ctrl.onMenuRefresh = { [weak self] in
            DispatchQueue.main.async {
                self?.refreshMenuBar()
            }
        }

        installSignalHandlers()
        setupMenuBar()

        let launchedHidden = CommandLine.arguments.contains("--hidden")
        if !launchedHidden {
            showWindow()
        }

        // First-run onboarding: deterministically verify privilege on hwQueue before prompting once
        if !launchedHidden {
            ctrl.driver.promptPrivilegeIfNeeded { _, msg in
                ctrl.showToast(msg)
            }
        }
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

    private func installSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { [weak self] in
            self?.controller?.shutdown()
            exit(0)
        }
        termSrc.resume()
        sigTermSource = termSrc

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { [weak self] in
            self?.controller?.shutdown()
            exit(0)
        }
        intSrc.resume()
        sigIntSource = intSrc
    }

    /// Enables native ⌘W (close window to tray) and ⌘Q (quit cleanly) shortcuts in accessory mode
    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        let closeItem = NSMenuItem(title: "关闭窗口", action: #selector(closeActiveWindow), keyEquivalent: "w")
        closeItem.target = self
        appMenu.addItem(closeItem)
        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 AgentGlow", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        refreshMenuBar()
    }

    private func refreshMenuBar() {
        guard let controller = controller, let button = statusItem?.button else { return }
        let st = controller.engine.effectiveState
        let dotColor: NSColor
        if !controller.driver.hardwareActive {
            dotColor = .systemGray
        } else {
            switch st {
            case .idle: dotColor = .systemGray
            case .working: dotColor = .systemGreen
            case .waiting: dotColor = .systemOrange
            case .done: dotColor = .systemTeal
            case .error: dotColor = .systemRed
            }
        }

        let img = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            dotColor.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
            return true
        }
        img.isTemplate = false
        button.image = img
        button.toolTip = "AgentGlow"

        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开 AgentGlow", action: #selector(showWindow), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let toggleTitle = controller.driver.hardwareActive ? "停止接管" : "开启接管"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleHardware), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let resetItem = NSMenuItem(title: "重置指示灯", action: #selector(resetState), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 AgentGlow", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func closeActiveWindow() {
        window?.orderOut(nil)
    }

    @objc private func showWindow() {
        guard let controller = controller else { return }
        controller.driver.refreshPrivilegeAndSleepStatus()
        controller.integrations.refresh()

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
            win.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            win.center()
            win.delegate = self
            win.isReleasedWhenClosed = false
            self.window = win
        }
        NSApp.activate()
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

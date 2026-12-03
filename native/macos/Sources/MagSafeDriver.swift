import AppKit
import Foundation

enum MagSafeColor: String, Codable {
    case system
    case off
    case green
    case orange
}

final class MagSafeDriver: ObservableObject {
    @Published private(set) var hardwareActive: Bool = false
    @Published private(set) var lidClosed: Bool = false
    @Published private(set) var hasPrivilege: Bool = false
    @Published private(set) var sleepDisabledActual: Bool = false
    @Published private(set) var liveLedColor: MagSafeColor = .system
    /// Duration of the current pattern step. Preview fades scale to this so a
    /// short 0.2s beat still breathes instead of being cut off mid-animation.
    @Published private(set) var liveStepDuration: TimeInterval = 1.5
    @Published private(set) var hardwareError: String?

    @Published var lidOnly: Bool {
        didSet {
            UserDefaults.standard.set(lidOnly, forKey: "lidOnly")
            restartPatternLoop()
        }
    }

    @Published var preventClamshellSleep: Bool {
        didSet {
            UserDefaults.standard.set(preventClamshellSleep, forKey: "preventClamshellSleep")
            if hardwareActive {
                if preventClamshellSleep && noSleepForTask { enableNoSleep() } else { disableNoSleep() }
            }
        }
    }

    private var currentState: AgentLightState = .idle
    private var forcePreview: Bool = false
    private var editorOverridePattern: [(MagSafeColor, Double)]?
    private var activePatterns: [AgentLightState: [(MagSafeColor, Double)]] = MagSafeDriver.defaultPatterns
    private var lastHwColor: MagSafeColor?
    private var stepIndex: Int = 0
    private var loopGeneration: Int = 0
    private var caffeinateProc: Process?
    private var pollTimer: Timer?
    private var noSleepForTask: Bool = false
    private var cachedPrivilege: Bool = false
    private var privilegeCheckTick: Int = 0
    private var wakeObserver: NSObjectProtocol?
    private var didShutdown: Bool = false
    private let hwQueue = DispatchQueue(label: "com.agentglow.magsafe", qos: .userInitiated)

    var onLidOpen: (() -> Void)?

    // Generous dwell times (>=350ms) strictly chained AFTER each SMC write completes.
    // All active patterns avoid macOS native solid charging LEDs and pure-amber fault blinks.
    static let defaultPatterns: [AgentLightState: [(MagSafeColor, Double)]] = [
        .idle: [(.system, 1.5)],
        .working: [
            (.green, 0.42),
            (.off, 0.38),
            (.green, 0.42),
            (.off, 1.80)
        ],
        .waiting: [
            (.green, 0.38),
            (.off, 0.35),
            (.green, 0.38),
            (.off, 0.35),
            (.green, 0.38),
            (.off, 1.40)
        ],
        .done: [
            (.green, 1.10),
            (.orange, 1.10)
        ],
        .error: [
            (.orange, 0.45),
            (.green, 0.45)
        ],
        // Asymmetric orange-then-green pulse with long pause: distinct from native
        // pure-amber charger fault blink and all other active patterns.
        .stalled: [
            (.orange, 0.45),
            (.off, 0.38),
            (.green, 0.45),
            (.off, 1.80)
        ]
    ]

    init() {
        let defaults = UserDefaults.standard
        self.lidOnly = defaults.object(forKey: "lidOnly") as? Bool ?? true
        self.preventClamshellSleep = defaults.object(forKey: "preventClamshellSleep") as? Bool ?? true
        self.activePatterns = PatternStore.shared.driverPatternMap()

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.hardwareActive else { return }
            self.lastHwColor = nil
            if self.preventClamshellSleep && self.noSleepForTask {
                self.enableNoSleep()
            }
            self.restartPatternLoop()
        }

        refreshPrivilegeAndSleepStatus()
    }

    deinit {
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    var isRunningFromDiskImage: Bool {
        Bundle.main.bundlePath.hasPrefix("/Volumes/")
    }

    var helperPath: String {
        if let resPath = Bundle.main.resourcePath {
            let bundled = (resPath as NSString).appendingPathComponent("magsafe_led")
            if FileManager.default.isExecutableFile(atPath: bundled) {
                return bundled
            }
        }
        return "/Applications/AgentGlow.app/Contents/Resources/magsafe_led"
    }

    func refreshPrivilegeAndSleepStatus() {
        hwQueue.async { [weak self] in
            autoreleasepool {
                guard let self = self else { return }
                let priv = self.checkPrivilegeSync()
                self.cachedPrivilege = priv
                let sleepDis = self.readActualSleepDisabledSync()
                let closed = self.readLidClosedSync()
                DispatchQueue.main.async {
                    if self.hasPrivilege != priv { self.hasPrivilege = priv }
                    if self.sleepDisabledActual != sleepDis { self.sleepDisabledActual = sleepDis }
                    if self.lidClosed != closed { self.lidClosed = closed }
                }
            }
        }
    }

    func promptPrivilegeIfNeeded(completion: @escaping (Bool, String) -> Void) {
        guard !isRunningFromDiskImage else { return }
        hwQueue.async { [weak self] in
            autoreleasepool {
                guard let self = self else { return }
                let priv = self.checkPrivilegeSync()
                self.cachedPrivilege = priv
                DispatchQueue.main.async {
                    self.hasPrivilege = priv
                    if !priv {
                        self.setupPrivilege(completion: completion)
                    }
                }
            }
        }
    }

    func setupPrivilege(completion: @escaping (Bool, String) -> Void) {
        if isRunningFromDiskImage {
            completion(false, L10n.tr("请先将 AgentGlow 拖入「应用程序」文件夹再授权", "Move AgentGlow to Applications before authorizing"))
            return
        }

        let user = NSUserName()
        let escapedBin = helperPath.replacingOccurrences(of: " ", with: "\\ ")
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, \(escapedBin)"

        // Encode the rule as base64 so a quote in the username or app path can never
        // break out of the single-quoted printf and inject a root shell command.
        let encoded = Data((rule + "\n").utf8).base64EncodedString()
        let tmpFile = "/tmp/agentglow.sudoers.\(ProcessInfo.processInfo.processIdentifier)"
        let shellCmd = "printf '%s' '\(encoded)' | /usr/bin/base64 -D > \(tmpFile) && chown root:wheel \(tmpFile) && chmod 0440 \(tmpFile) && /usr/sbin/visudo -cf \(tmpFile) && mv -f \(tmpFile) /etc/sudoers.d/agentglow || { rm -f \(tmpFile); exit 1; }"
        let escapedShell = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escapedShell)\" with administrator privileges"

        hwQueue.async { [weak self] in
            autoreleasepool {
                guard let self = self else { return }
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", script]
                proc.standardOutput = FileHandle.nullDevice
                let errPipe = Pipe()
                proc.standardError = errPipe
                let errHandle = errPipe.fileHandleForReading

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let errData = errHandle.readDataToEndOfFile()
                    try? errHandle.close()

                    if proc.terminationStatus == 0 {
                        let verified = self.checkPrivilegeSync()
                        self.cachedPrivilege = verified
                        DispatchQueue.main.async {
                            self.hasPrivilege = verified
                            if verified {
                                self.hardwareError = nil
                                if self.hardwareActive && self.preventClamshellSleep && self.noSleepForTask {
                                    self.enableNoSleep()
                                }
                                if self.hardwareActive {
                                    self.lastHwColor = nil
                                    self.restartPatternLoop()
                                }
                                completion(true, L10n.tr("权限已授予并生效", "Permission granted and active"))
                            } else {
                                completion(false, L10n.tr("权限校验未通过，请重试", "Permission verification failed. Please retry."))
                            }
                        }
                    } else {
                        let errStr = String(data: errData, encoding: .utf8) ?? ""
                        let cancelled = errStr.contains("-128") || errStr.lowercased().contains("canceled")
                        DispatchQueue.main.async {
                            completion(false, cancelled
                                ? L10n.tr("已取消授权", "Authorization canceled")
                                : L10n.tr("授权未完成", "Authorization incomplete"))
                        }
                    }
                } catch {
                    try? errHandle.close()
                    DispatchQueue.main.async {
                        completion(false, L10n.tr("授权调用失败", "Failed to request authorization"))
                    }
                }
            }
        }
    }

    func reloadPatterns(_ next: [AgentLightState: [(MagSafeColor, Double)]]) {
        activePatterns = next
        if hardwareActive && currentState != .idle && editorOverridePattern == nil {
            restartPatternLoop()
        }
    }

    /// Drives the physical MagSafe LED with an in-progress custom pattern from the editor
    /// without mutating AgentStateEngine or clamshell sleep settings.
    func setEditorHardwarePreview(_ steps: [(MagSafeColor, Double)]?) {
        if let steps, !steps.isEmpty {
            editorOverridePattern = steps
            lastHwColor = nil
            restartPatternLoop()
        } else if editorOverridePattern != nil {
            editorOverridePattern = nil
            lastHwColor = nil
            if hardwareActive {
                restartPatternLoop()
            } else {
                loopGeneration += 1
                liveStepDuration = 1.2
                liveLedColor = .system
                hwQueue.async { [weak self] in
                    autoreleasepool {
                        self?.writeLedSync(.system)
                    }
                }
            }
        }
    }

    func updateState(_ state: AgentLightState, forcePreview: Bool) {
        guard state != currentState || forcePreview != self.forcePreview else { return }
        self.currentState = state
        self.forcePreview = forcePreview
        self.stepIndex = 0
        if forcePreview && state != .idle && !hardwareActive {
            start()
        } else if hardwareActive {
            restartPatternLoop()
        }
    }

    /// Clamshell no-sleep follows real agent activity, not app launch.
    func setNoSleepForActiveTask(_ active: Bool) {
        noSleepForTask = active
        guard hardwareActive else { return }
        if active && preventClamshellSleep { enableNoSleep() } else { disableNoSleep() }
    }

    /// Recovery path for a previous crash / SIGKILL that left disablesleep=1 behind.
    func recoverStaleNoSleep() {
        noSleepForTask = false
        disableNoSleep()
    }

    /// Called shortly after launch: if there is no active agent task and the
    /// system still reports SleepDisabled=1, force it back to 0. This covers a
    /// SIGKILL between UserDefaults write and disk flush.
    func armStartupNoSleepFallback() {
        guard !noSleepForTask else { return }
        hwQueue.async { [weak self] in
            autoreleasepool {
                guard let self else { return }
                guard self.checkPrivilegeSync() else { return }
                if self.readActualSleepDisabledSync() {
                    self.runSudoSync(["/usr/bin/pmset", "-a", "disablesleep", "0"])
                    let actual = self.readActualSleepDisabledSync()
                    DispatchQueue.main.async { self.sleepDisabledActual = actual }
                    NSLog("[AgentGlow] cleared stale SleepDisabled on startup fallback")
                }
            }
        }
    }

    /// Explicitly removes the NOPASSWD sudoers rule (called from the menu bar).
    func removePrivilege(completion: @escaping (Bool, String) -> Void) {
        let script = "do shell script \"rm -f /etc/sudoers.d/agentglow\" with administrator privileges"
        hwQueue.async { [weak self] in
            autoreleasepool {
                guard let self else { return }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-e", script]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do {
                    try p.run()
                    p.waitUntilExit()
                    let ok = p.terminationStatus == 0
                    let stillPriv = self.checkPrivilegeSync()
                    self.cachedPrivilege = stillPriv
                    DispatchQueue.main.async {
                        self.hasPrivilege = stillPriv
                        completion(ok, ok
                            ? L10n.tr("系统授权已清除", "System permission revoked")
                            : L10n.tr("清除未完成", "Revocation canceled"))
                    }
                } catch {
                    DispatchQueue.main.async { completion(false, L10n.tr("清除失败", "Failed to revoke permission")) }
                }
            }
        }
    }

    func start() {
        didShutdown = false
        hardwareActive = true
        lastHwColor = nil

        // Never disable sleep just because the app was opened.
        if noSleepForTask && preventClamshellSleep {
            enableNoSleep()
        } else {
            disableNoSleep()
        }
        startPolling()
        restartPatternLoop()
    }

    func stop() {
        hardwareActive = false
        forcePreview = false
        editorOverridePattern = nil
        loopGeneration += 1
        pollTimer?.invalidate()
        pollTimer = nil
        hardwareError = nil
        liveStepDuration = 1.2
        liveLedColor = .system
        lastHwColor = nil
        disableNoSleep()
        hwQueue.async { [weak self] in
            autoreleasepool {
                self?.writeLedSync(.system)
            }
        }
    }

    /// Idempotent blocking cleanup called on quit / SIGTERM / SIGINT
    func shutdownSync() {
        guard !didShutdown else { return }
        didShutdown = true
        hardwareActive = false
        forcePreview = false
        editorOverridePattern = nil
        loopGeneration += 1
        pollTimer?.invalidate()
        pollTimer = nil

        hwQueue.sync {
            autoreleasepool {
                self.stopCaffeinateOnQueue()
                self.runSudoSync(["/usr/bin/pmset", "-a", "disablesleep", "0"])
                self.writeLedSync(.system)
            }
        }
    }

    private func enableNoSleep() {
        hwQueue.async { [weak self] in
            autoreleasepool {
                guard let self = self else { return }
                self.runSudoSync(["/usr/bin/pmset", "-a", "disablesleep", "1"])
                let actual = self.readActualSleepDisabledSync()
                self.startCaffeinateOnQueueIfNeeded()
                DispatchQueue.main.async {
                    self.sleepDisabledActual = actual
                }
            }
        }
    }

    private func disableNoSleep() {
        hwQueue.async { [weak self] in
            autoreleasepool {
                guard let self = self else { return }
                self.stopCaffeinateOnQueue()
                self.runSudoSync(["/usr/bin/pmset", "-a", "disablesleep", "0"])
                let actual = self.readActualSleepDisabledSync()
                DispatchQueue.main.async {
                    self.sleepDisabledActual = actual
                }
            }
        }
    }

    private func startCaffeinateOnQueueIfNeeded() {
        if let existing = caffeinateProc, existing.isRunning { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        // -w binds caffeinate lifetime to our PID: even kill -9 will never leave an orphan caffeinate!
        p.arguments = ["-s", "-w", "\(ProcessInfo.processInfo.processIdentifier)"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        caffeinateProc = p
    }

    private func stopCaffeinateOnQueue() {
        if let p = caffeinateProc {
            if p.isRunning { p.terminate() }
            caffeinateProc = nil
        }
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let wantsNoSleep = self.hardwareActive && self.noSleepForTask && self.preventClamshellSleep
            self.hwQueue.async { [weak self] in
                autoreleasepool {
                    guard let self = self else { return }
                    let closed = self.readLidClosedSync()
                    self.privilegeCheckTick += 1
                    if self.privilegeCheckTick % 10 == 1 {
                        self.cachedPrivilege = self.checkPrivilegeSync()
                    }
                    let priv = self.cachedPrivilege
                    var sleepDis = self.readActualSleepDisabledSync()

                    // Self-heal only while a task is actually running.
                    if wantsNoSleep && priv && !sleepDis {
                        self.runSudoSync(["/usr/bin/pmset", "-a", "disablesleep", "1"])
                        sleepDis = self.readActualSleepDisabledSync()
                    }

                    let finalSleepDis = sleepDis
                    DispatchQueue.main.async {
                        if priv != self.hasPrivilege {
                            self.hasPrivilege = priv
                        }
                        if closed != self.lidClosed {
                            self.lidClosed = closed
                            if !closed {
                                self.onLidOpen?()
                            }
                            self.lastHwColor = nil
                            self.restartPatternLoop()
                        }
                        if finalSleepDis != self.sleepDisabledActual {
                            self.sleepDisabledActual = finalSleepDis
                        }
                    }
                }
            }
        }
    }

    private func restartPatternLoop() {
        loopGeneration += 1
        let gen = loopGeneration
        stepIndex = 0
        guard hardwareActive || editorOverridePattern != nil else {
            liveLedColor = .system
            return
        }
        runNextStep(generation: gen)
    }

    private func runNextStep(generation gen: Int) {
        let isEditorPreview = (editorOverridePattern != nil)
        guard hardwareActive || isEditorPreview, gen == loopGeneration else { return }

        if !isEditorPreview && currentState == .idle {
            let needWrite = (lastHwColor != .system)
            lastHwColor = .system
            hwQueue.async { [weak self] in
                autoreleasepool {
                    guard let self = self else { return }
                    if needWrite {
                        self.writeLedSync(.system)
                    }
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, gen == self.loopGeneration else { return }
                        self.liveStepDuration = 1.2
                        self.liveLedColor = .system
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                            self?.runNextStep(generation: gen)
                        }
                    }
                }
            }
            return
        }

        let pattern = editorOverridePattern ?? activePatterns[currentState] ?? Self.defaultPatterns[currentState] ?? [(.system, 1.0)]
        let (color, delay) = pattern[stepIndex % pattern.count]
        stepIndex = (stepIndex + 1) % pattern.count

        let physicalShouldYield = !isEditorPreview && lidOnly && !lidClosed && !forcePreview
        let needSystemReset = physicalShouldYield && (lastHwColor != .system)
        if physicalShouldYield {
            lastHwColor = .system
        } else {
            lastHwColor = color
        }

        hwQueue.async { [weak self] in
            autoreleasepool {
                guard let self = self else { return }
                if physicalShouldYield {
                    if needSystemReset {
                        self.writeLedSync(.system)
                    }
                } else {
                    self.writeLedSync(color)
                }

                DispatchQueue.main.async { [weak self] in
                    guard let self = self, gen == self.loopGeneration else { return }
                    // UI orb reflects active Agent pattern even while open-lid yields physical MagSafe to macOS
                    self.liveStepDuration = delay
                    self.liveLedColor = color
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.runNextStep(generation: gen)
                    }
                }
            }
        }
    }

    private func checkPrivilegeSync() -> Bool {
        guard !isRunningFromDiskImage,
              FileManager.default.isExecutableFile(atPath: helperPath) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", helperPath, "read"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }

    private func readActualSleepDisabledSync() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g"]
        let pipe = Pipe()
        let handle = pipe.fileHandleForReading
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            let data = handle.readDataToEndOfFile()
            p.waitUntilExit()
            try? handle.close()
            let out = String(data: data, encoding: .utf8) ?? ""
            return out.range(of: #"SleepDisabled\s+1\b"#, options: .regularExpression) != nil
        } catch {
            try? handle.close()
            return false
        }
    }

    private func readLidClosedSync() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        p.arguments = ["-r", "-k", "AppleClamshellState", "-d", "4"]
        let pipe = Pipe()
        let handle = pipe.fileHandleForReading
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            let data = handle.readDataToEndOfFile()
            p.waitUntilExit()
            try? handle.close()
            let out = String(data: data, encoding: .utf8) ?? ""
            return out.contains("\"AppleClamshellState\" = Yes")
        } catch {
            try? handle.close()
            return false
        }
    }

    private func writeLedSync(_ color: MagSafeColor) {
        guard !isRunningFromDiskImage,
              FileManager.default.isExecutableFile(atPath: helperPath) else { return }
        let ok = runSudoSync([helperPath, color.rawValue])
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if ok {
                if self.hardwareError != nil { self.hardwareError = nil }
            } else if self.hardwareError == nil {
                self.hardwareError = L10n.tr(
                    "指示灯写入失败：请检查系统授权与机型支持",
                    "LED write failed: check system permission and Mac model"
                )
            }
        }
    }

    @discardableResult
    private func runSudoSync(_ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n"] + args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }
}

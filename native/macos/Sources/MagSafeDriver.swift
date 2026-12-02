import Foundation

enum MagSafeColor: String {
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

    // Single source of truth: updated at the EXACT moment hardware SMC switches
    @Published private(set) var liveLedColor: MagSafeColor = .system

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
                if preventClamshellSleep { enableNoSleep() } else { disableNoSleep() }
            }
        }
    }

    private var currentState: AgentLightState = .idle
    private var forcePreview: Bool = false
    private var lastHwColor: MagSafeColor?
    private var stepIndex: Int = 0
    private var loopGeneration: Int = 0
    private var caffeinateProc: Process?
    private var pollTimer: Timer?
    private let hwQueue = DispatchQueue(label: "com.agentglow.magsafe", qos: .userInitiated)

    var onLidOpen: (() -> Void)?

    // Generous dwell times (>=350ms) strictly chained AFTER each SMC write completes
    static let patterns: [AgentLightState: [(MagSafeColor, Double)]] = [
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
        ]
    ]

    init() {
        let defaults = UserDefaults.standard
        self.lidOnly = defaults.object(forKey: "lidOnly") as? Bool ?? true
        self.preventClamshellSleep = defaults.object(forKey: "preventClamshellSleep") as? Bool ?? true
        refreshPrivilegeAndSleepStatus()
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
            guard let self = self else { return }
            let priv = self.checkPrivilegeSync()
            let sleepDis = self.readActualSleepDisabledSync()
            DispatchQueue.main.async {
                self.hasPrivilege = priv
                self.sleepDisabledActual = sleepDis
            }
        }
    }

    func setupPrivilege(completion: @escaping (Bool, String) -> Void) {
        let user = NSUserName()
        let escapedBin = helperPath.replacingOccurrences(of: " ", with: "\\ ")
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, \(escapedBin)"
        let shellCmd = "printf '%s\\n' '\(rule)' > /etc/sudoers.d/agentglow && chmod 440 /etc/sudoers.d/agentglow && visudo -cf /etc/sudoers.d/agentglow"
        let escapedShell = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escapedShell)\" with administrator privileges"

        hwQueue.async { [weak self] in
            guard let self = self else { return }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            let errPipe = Pipe()
            proc.standardError = errPipe
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    DispatchQueue.main.async {
                        self.hasPrivilege = true
                        if self.hardwareActive && self.preventClamshellSleep {
                            self.enableNoSleep()
                        }
                        if self.hardwareActive {
                            self.restartPatternLoop()
                        }
                        completion(true, "已授予 MagSafe 3 与合盖防休眠免密权限，立即生效")
                    }
                } else {
                    let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "授权已取消"
                    DispatchQueue.main.async {
                        completion(false, errStr.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    completion(false, error.localizedDescription)
                }
            }
        }
    }

    func updateState(_ state: AgentLightState, forcePreview: Bool) {
        self.currentState = state
        self.forcePreview = forcePreview
        self.stepIndex = 0
        if forcePreview && state != .idle && !hardwareActive {
            start()
        } else if hardwareActive {
            restartPatternLoop()
        }
    }

    func start() {
        hardwareActive = true
        if preventClamshellSleep {
            enableNoSleep()
        }
        startPolling()
        restartPatternLoop()
    }

    func stop() {
        hardwareActive = false
        forcePreview = false
        loopGeneration += 1
        pollTimer?.invalidate()
        pollTimer = nil
        liveLedColor = .system
        lastHwColor = nil
        disableNoSleep()
        hwQueue.async { [weak self] in
            self?.writeLedSync(.system)
        }
    }

    /// Blocking cleanup called on applicationWillTerminate so pmset & MagSafe ALWAYS restore before exit
    func shutdownSync() {
        hardwareActive = false
        forcePreview = false
        loopGeneration += 1
        pollTimer?.invalidate()
        pollTimer = nil
        caffeinateProc?.terminate()
        caffeinateProc = nil
        hwQueue.sync {
            self.runSudoSync(["/usr/bin/pmset", "-a", "disablesleep", "0"])
            self.writeLedSync(.system)
        }
    }

    private func enableNoSleep() {
        hwQueue.async { [weak self] in
            guard let self = self else { return }
            self.runSudoSync(["/usr/bin/pmset", "-a", "disablesleep", "1"])
            let actual = self.readActualSleepDisabledSync()
            DispatchQueue.main.async {
                self.sleepDisabledActual = actual
                if self.caffeinateProc == nil {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
                    p.arguments = ["-s"]
                    try? p.run()
                    self.caffeinateProc = p
                }
            }
        }
    }

    private func disableNoSleep() {
        caffeinateProc?.terminate()
        caffeinateProc = nil
        hwQueue.async { [weak self] in
            guard let self = self else { return }
            self.runSudoSync(["/usr/bin/pmset", "-a", "disablesleep", "0"])
            let actual = self.readActualSleepDisabledSync()
            DispatchQueue.main.async {
                self.sleepDisabledActual = actual
            }
        }
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.hwQueue.async { [weak self] in
                guard let self = self else { return }
                let closed = self.readLidClosedSync()
                let sleepDis = self.readActualSleepDisabledSync()
                DispatchQueue.main.async {
                    if closed != self.lidClosed {
                        self.lidClosed = closed
                        if !closed {
                            self.onLidOpen?()
                        }
                        self.restartPatternLoop()
                    }
                    if sleepDis != self.sleepDisabledActual {
                        self.sleepDisabledActual = sleepDis
                    }
                }
            }
        }
    }

    private func restartPatternLoop() {
        loopGeneration += 1
        let gen = loopGeneration
        guard hardwareActive else {
            liveLedColor = .system
            return
        }
        runNextStep(generation: gen)
    }

    private func runNextStep(generation gen: Int) {
        guard hardwareActive, gen == loopGeneration else { return }

        let shouldYieldToSystem = (lidOnly && !lidClosed && !forcePreview) || currentState == .idle
        if shouldYieldToSystem {
            let needWrite = (lastHwColor != .system)
            lastHwColor = .system
            hwQueue.async { [weak self] in
                guard let self = self else { return }
                if needWrite {
                    self.writeLedSync(.system)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    if gen == self.loopGeneration {
                        self.liveLedColor = .system
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                        self?.runNextStep(generation: gen)
                    }
                }
            }
            return
        }

        let pattern = Self.patterns[currentState] ?? [(.system, 1.0)]
        let (color, delay) = pattern[stepIndex % pattern.count]
        stepIndex = (stepIndex + 1) % pattern.count
        lastHwColor = color

        // Strictly chain UI preview & next frame AFTER SMC write finishes -> 100% locked sync
        hwQueue.async { [weak self] in
            guard let self = self else { return }
            self.writeLedSync(color)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if gen == self.loopGeneration {
                    self.liveLedColor = color
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.runNextStep(generation: gen)
                }
            }
        }
    }

    private func checkPrivilegeSync() -> Bool {
        guard FileManager.default.isExecutableFile(atPath: helperPath) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", helperPath, "read"]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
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
        p.standardOutput = pipe
        do {
            try p.run()
            p.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return out.range(of: #"SleepDisabled\s+1\b"#, options: .regularExpression) != nil
        } catch {
            return false
        }
    }

    private func readLidClosedSync() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        p.arguments = ["-r", "-k", "AppleClamshellState", "-d", "4"]
        let pipe = Pipe()
        p.standardOutput = pipe
        do {
            try p.run()
            p.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return out.contains("\"AppleClamshellState\" = Yes")
        } catch {
            return false
        }
    }

    private func writeLedSync(_ color: MagSafeColor) {
        guard FileManager.default.isExecutableFile(atPath: helperPath) else { return }
        runSudoSync([helperPath, color.rawValue])
    }

    private func runSudoSync(_ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n"] + args
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        try? p.run()
        p.waitUntilExit()
    }
}

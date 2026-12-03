import AppKit
import CoreGraphics
import EventKit
import Foundation

enum RemindersAuthState: Equatable {
    case notDetermined
    case authorized
    case denied
}

/// Zero-third-party-app native push notifications from Mac to iPhone & Apple Watch
/// via Apple EventKit Reminders synced over the user's own iCloud account.
///
/// How it avoids both spam and Reminders clutter:
/// - Writes exclusively into a dedicated "AgentIris" reminder list (never touches personal lists).
/// - Schedules the alarm `graceSeconds` ahead (10s / 15s / 30s), giving iCloud 3–8s to sync to iPhone/Watch
///   BEFORE the alarm fires AND giving the user a grace window to respond/open the lid.
/// - Opening the lid or resuming `.working`/`.idle` deletes pending & old AgentIris reminders cleanly.
final class NativePhoneNotifier: ObservableObject {
    static let listTitle = "AgentIris"
    static let graceOptions: [Int] = [10, 15, 30]

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "agentiris.phonePush.enabled")
            if !enabled {
                clearAllManagedReminders()
            }
        }
    }

    @Published var onlyWhenAway: Bool {
        didSet {
            UserDefaults.standard.set(onlyWhenAway, forKey: "agentiris.phonePush.onlyWhenAway")
        }
    }

    @Published var graceSeconds: Int {
        didSet {
            let clamped = Self.graceOptions.contains(graceSeconds) ? graceSeconds : 15
            if clamped != graceSeconds {
                graceSeconds = clamped
                return
            }
            UserDefaults.standard.set(graceSeconds, forKey: "agentiris.phonePush.graceSeconds")
        }
    }

    @Published var notifyWaiting: Bool {
        didSet { UserDefaults.standard.set(notifyWaiting, forKey: "agentiris.phonePush.waiting") }
    }
    @Published var notifyError: Bool {
        didSet { UserDefaults.standard.set(notifyError, forKey: "agentiris.phonePush.error") }
    }
    @Published var notifyStalled: Bool {
        didSet { UserDefaults.standard.set(notifyStalled, forKey: "agentiris.phonePush.stalled") }
    }
    @Published var notifyDone: Bool {
        didSet { UserDefaults.standard.set(notifyDone, forKey: "agentiris.phonePush.done") }
    }

    @Published private(set) var authState: RemindersAuthState = .notDetermined
    @Published private(set) var isICloudBacked: Bool = false
    @Published private(set) var syncSourceName: String = ""
    @Published private(set) var lastPushStatus: String?
    @Published private(set) var isBusy: Bool = false

    private let store = EKEventStore()
    private let queue = DispatchQueue(label: "com.agentiris.phonepush", qos: .utility)
    private var lastSentKey: String = ""
    private var lastSentAt: Date = .distantPast
    private var testCleanupWork: DispatchWorkItem?
    private let cooldownSeconds: TimeInterval = 50
    private let awayIdleThresholdSeconds: TimeInterval = 45

    var onToast: ((String) -> Void)?

    init() {
        let d = UserDefaults.standard
        self.enabled = d.bool(forKey: "agentiris.phonePush.enabled")
        self.onlyWhenAway = d.object(forKey: "agentiris.phonePush.onlyWhenAway") as? Bool ?? true
        let savedGrace = d.object(forKey: "agentiris.phonePush.graceSeconds") as? Int ?? 15
        self.graceSeconds = Self.graceOptions.contains(savedGrace) ? savedGrace : 15
        self.notifyWaiting = d.object(forKey: "agentiris.phonePush.waiting") as? Bool ?? true
        self.notifyError = d.object(forKey: "agentiris.phonePush.error") as? Bool ?? true
        self.notifyStalled = d.object(forKey: "agentiris.phonePush.stalled") as? Bool ?? true
        self.notifyDone = d.object(forKey: "agentiris.phonePush.done") as? Bool ?? true
        refreshAuthStatus()
    }

    func refreshAuthStatus() {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        let mapped: RemindersAuthState
        if #available(macOS 14.0, *) {
            switch status {
            case .fullAccess:
                mapped = .authorized
            case .notDetermined:
                mapped = .notDetermined
            case .denied, .restricted, .writeOnly:
                mapped = .denied
            @unknown default:
                mapped = .denied
            }
        } else {
            switch status {
            case .authorized:
                mapped = .authorized
            case .notDetermined:
                mapped = .notDetermined
            default:
                mapped = .denied
            }
        }

        if DispatchQueue.isMain {
            authState = mapped
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.authState = mapped
            }
        }

        if mapped == .authorized {
            inspectICloudSource()
        }
    }

    func setEnabledWithAuthorization(_ next: Bool) {
        if !next {
            enabled = false
            onToast?(L10n.tr("已关闭原生手机推送", "Native phone push disabled"))
            return
        }

        refreshAuthStatus()
        switch authState {
        case .authorized:
            enabled = true
            ensureListExists()
            onToast?(L10n.tr("已开启 iCloud 原生手机推送", "iCloud native phone push enabled"))
        case .notDetermined:
            requestAuthorization { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.enabled = true
                    self.ensureListExists()
                    self.onToast?(L10n.tr("提醒事项已授权，手机推送已开启", "Reminders authorized, phone push enabled"))
                } else {
                    self.enabled = false
                    self.onToast?(L10n.tr("未授予提醒事项权限", "Reminders permission not granted"))
                }
            }
        case .denied:
            enabled = false
            onToast?(L10n.tr("请在「系统设置 → 隐私与安全性 → 提醒事项」中允许 AgentIris", "Allow AgentIris in System Settings → Privacy & Security → Reminders"))
        }
    }

    func requestAuthorization(completion: ((Bool) -> Void)? = nil) {
        isBusy = true
        if #available(macOS 14.0, *) {
            store.requestFullAccessToReminders { [weak self] granted, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isBusy = false
                    self.refreshAuthStatus()
                    completion?(granted)
                }
            }
        } else {
            store.requestAccess(to: .reminder) { [weak self] granted, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isBusy = false
                    self.refreshAuthStatus()
                    completion?(granted)
                }
            }
        }
    }

    func openRemindersPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Live Agent State Integration

    func handleStateTransition(state: AgentLightState, sessions: [AgentSession], lidClosed: Bool) {
        // When human responded or agent resumed working/idle, cancel any pending grace-period reminder
        // and wipe delivered AgentIris alerts so the Reminders app stays completely clean.
        if state == .working || state == .idle {
            lastSentKey = ""
            if authState == .authorized {
                clearAllManagedReminders()
            }
            return
        }

        guard enabled, authState == .authorized else { return }
        guard shouldNotify(for: state) else { return }

        // Ignore synthetic manual previews from /state/... or manual UI tests.
        let realSessions = sessions.filter { $0.agent != "manual" }
        guard !realSessions.isEmpty else { return }

        if onlyWhenAway && !isUserAway(lidClosed: lidClosed) {
            return
        }

        // Pick the highest-priority session driving this state.
        guard let top = realSessions
            .filter({ $0.state == state })
            .sorted(by: { $0.updatedAt > $1.updatedAt })
            .first ?? realSessions.max(by: { $0.state.priority < $1.state.priority }) else {
            return
        }

        let dedupKey = "\(top.id):\(state.rawValue)"
        let now = Date()
        if dedupKey == lastSentKey && now.timeIntervalSince(lastSentAt) < cooldownSeconds {
            return
        }
        lastSentKey = dedupKey
        lastSentAt = now

        let agentName = AgentVisualCatalog.displayName(for: top.agent)
        let (title, notes, priority) = buildReminderPayload(agentName: agentName, state: state, detail: top.detail, now: now)
        let lead = TimeInterval(max(10, graceSeconds))

        scheduleReminder(title: title, notes: notes, priority: priority, delaySeconds: lead) { [weak self] ok, statusText in
            DispatchQueue.main.async {
                self?.lastPushStatus = statusText
                if !ok {
                    NSLog("[AgentIris] Phone push failed: \(statusText)")
                }
            }
        }
    }

    func handleLidOpened() {
        lastSentKey = ""
        guard authState == .authorized else { return }
        clearAllManagedReminders()
    }

    func sendTestPush() {
        refreshAuthStatus()
        switch authState {
        case .denied:
            onToast?(L10n.tr("请先在系统设置中允许访问「提醒事项」", "Enable Reminders access in System Settings first"))
            openRemindersPrivacySettings()
            return
        case .notDetermined:
            requestAuthorization { [weak self] granted in
                if granted {
                    self?.dispatchTestReminder()
                } else {
                    self?.onToast?(L10n.tr("未授予提醒事项权限", "Reminders permission not granted"))
                }
            }
            return
        case .authorized:
            dispatchTestReminder()
        }
    }

    private func dispatchTestReminder() {
        isBusy = true
        let stamp = Self.timeStamp(Date())
        let title = L10n.tr("✨ AgentIris 手机推送测试", "✨ AgentIris Push Test")
        let notes = L10n.tr(
            "零第三方 App · 由 Mac 通过 iCloud 提醒事项原生推送（\(stamp)），45 秒后自动清理",
            "Zero extra apps · Native push via iCloud Reminders (\(stamp)), auto-cleaned in 45s"
        )
        scheduleReminder(title: title, notes: notes, priority: 1, delaySeconds: 10) { [weak self] ok, statusText in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.lastPushStatus = statusText
                if ok {
                    self.onToast?(L10n.tr("已写入 iCloud 提醒，约 10 秒后手机/手表将震动提醒", "Scheduled via iCloud — check iPhone/Watch in ~10s"))
                    self.testCleanupWork?.cancel()
                    let cleanup = DispatchWorkItem { [weak self] in
                        self?.clearAllManagedReminders()
                    }
                    self.testCleanupWork = cleanup
                    DispatchQueue.main.asyncAfter(deadline: .now() + 55.0, execute: cleanup)
                } else {
                    self.onToast?(statusText)
                }
            }
        }
    }

    func clearAllManagedReminders(showFeedback: Bool = false) {
        guard authState == .authorized else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.store.reset()
            guard let cal = self.findAgentIrisCalendarOnQueue() else {
                if showFeedback {
                    DispatchQueue.main.async {
                        self.onToast?(L10n.tr("AgentIris 提醒列表已清空", "AgentIris reminders cleared"))
                    }
                }
                return
            }
            let pred = self.store.predicateForReminders(in: [cal])
            let sem = DispatchSemaphore(value: 0)
            var items: [EKReminder] = []
            self.store.fetchReminders(matching: pred) { fetched in
                items = fetched ?? []
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 3.0)

            var removed = 0
            for r in items {
                do {
                    try self.store.remove(r, commit: false)
                    removed += 1
                } catch {
                    NSLog("[AgentIris] Failed removing reminder: \(error)")
                }
            }
            if removed > 0 {
                try? self.store.commit()
            }
            if showFeedback {
                DispatchQueue.main.async {
                    self.onToast?(L10n.tr("已清理 \(removed) 条提醒记录", "Cleared \(removed) reminder(s)"))
                }
            }
        }
    }

    // MARK: - Private EventKit Implementation

    private func shouldNotify(for state: AgentLightState) -> Bool {
        switch state {
        case .waiting: return notifyWaiting
        case .error: return notifyError
        case .stalled: return notifyStalled
        case .done: return notifyDone
        case .working, .idle: return false
        }
    }

    private func isUserAway(lidClosed: Bool) -> Bool {
        if lidClosed { return true }
        // kCGAnyInputEventType (UInt32.max): seconds since last keyboard, mouse, or trackpad input.
        if let anyInput = CGEventType(rawValue: UInt32.max) {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
            if idle >= awayIdleThresholdSeconds {
                return true
            }
        }
        return false
    }

    private func buildReminderPayload(agentName: String, state: AgentLightState, detail: String, now: Date) -> (String, String, Int) {
        let stamp = Self.timeStamp(now)
        let cleanDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = cleanDetail.isEmpty ? "" : " (\(cleanDetail))"

        switch state {
        case .waiting:
            return (
                L10n.tr("⚡ \(agentName) 等待决策", "⚡ \(agentName) Needs Input"),
                L10n.tr("需要你回到 Mac 确认权限或选择方案\(suffix) · \(stamp)", "Waiting for your approval or decision\(suffix) · \(stamp)"),
                1
            )
        case .error:
            return (
                L10n.tr("⚠️ \(agentName) 执行异常", "⚠️ \(agentName) Error"),
                L10n.tr("工具调用或任务执行出错\(suffix) · \(stamp)", "Tool execution or run failed\(suffix) · \(stamp)"),
                1
            )
        case .stalled:
            return (
                L10n.tr("⏸ \(agentName) 疑似卡住", "⏸ \(agentName) Stalled"),
                L10n.tr("会话已超过 2 分钟无新心跳 · \(stamp)", "No heartbeat for over 2 minutes · \(stamp)"),
                5
            )
        case .done:
            return (
                L10n.tr("✅ \(agentName) 任务完成", "✅ \(agentName) Completed"),
                L10n.tr("后台任务已结束，随时可以验收 · \(stamp)", "Background task finished · \(stamp)"),
                0
            )
        case .working, .idle:
            return ("AgentIris", stamp, 0)
        }
    }

    private func inspectICloudSource() {
        queue.async { [weak self] in
            guard let self else { return }
            self.store.reset()
            let (source, isCloud) = self.preferredSourceOnQueue()
            let label = source?.title ?? L10n.tr("本机", "Local")
            DispatchQueue.main.async {
                self.isICloudBacked = isCloud
                self.syncSourceName = label
            }
        }
    }

    private func ensureListExists() {
        queue.async { [weak self] in
            guard let self else { return }
            self.store.reset()
            _ = self.findOrCreateAgentIrisCalendarOnQueue()
            let (source, isCloud) = self.preferredSourceOnQueue()
            let label = source?.title ?? L10n.tr("本机", "Local")
            DispatchQueue.main.async {
                self.isICloudBacked = isCloud
                self.syncSourceName = label
            }
        }
    }

    private func scheduleReminder(
        title: String,
        notes: String,
        priority: Int,
        delaySeconds: TimeInterval,
        completion: @escaping (Bool, String) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.store.reset()
            guard let cal = self.findOrCreateAgentIrisCalendarOnQueue() else {
                completion(false, L10n.tr("未能创建提醒事项列表，请检查系统设置中的 iCloud 提醒事项", "Could not create Reminders list. Check iCloud Reminders settings."))
                return
            }

            // Keep the dedicated AgentIris list tidy by clearing stale items before adding the latest one.
            let pred = self.store.predicateForReminders(in: [cal])
            let sem = DispatchSemaphore(value: 0)
            var existing: [EKReminder] = []
            self.store.fetchReminders(matching: pred) { fetched in
                existing = fetched ?? []
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 2.5)
            for old in existing {
                try? self.store.remove(old, commit: false)
            }

            let fireDate = Date().addingTimeInterval(delaySeconds)
            let reminder = EKReminder(eventStore: self.store)
            reminder.calendar = cal
            reminder.title = title
            reminder.notes = notes
            reminder.priority = priority
            reminder.isCompleted = false

            var comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
            comps.timeZone = TimeZone.current
            reminder.dueDateComponents = comps
            reminder.addAlarm(EKAlarm(absoluteDate: fireDate))

            do {
                try self.store.save(reminder, commit: true)
                let srcName = cal.source?.title ?? "iCloud"
                let isCloud = cal.source?.sourceType == .calDAV
                DispatchQueue.main.async {
                    self.isICloudBacked = isCloud
                    self.syncSourceName = srcName
                }
                let fireStr = Self.timeStamp(fireDate)
                completion(true, L10n.tr("已同步至 \(srcName) · 预计 \(fireStr) 提醒", "Synced to \(srcName) · Alert at \(fireStr)"))
            } catch {
                completion(false, L10n.tr("写入提醒失败：\(error.localizedDescription)", "Failed saving reminder: \(error.localizedDescription)"))
            }
        }
    }

    private func preferredSourceOnQueue() -> (EKSource?, Bool) {
        // 1. Prefer iCloud CalDAV source so reminders sync automatically to iPhone & Apple Watch.
        if let icloud = store.sources.first(where: {
            $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("icloud")
        }) {
            return (icloud, true)
        }
        // 2. Next prefer the user's default reminders source if it is cloud-backed (CalDAV / Exchange).
        if let defSrc = store.defaultCalendarForNewReminders()?.source,
           defSrc.sourceType == .calDAV || defSrc.sourceType == .exchange {
            return (defSrc, true)
        }
        // 3. Any other CalDAV / Exchange source.
        if let anyCloud = store.sources.first(where: { $0.sourceType == .calDAV || $0.sourceType == .exchange }) {
            return (anyCloud, true)
        }
        // 4. Fallback to default or local source.
        let fallback = store.defaultCalendarForNewReminders()?.source
            ?? store.sources.first(where: { $0.sourceType == .local })
            ?? store.sources.first
        return (fallback, false)
    }

    private func findAgentIrisCalendarOnQueue() -> EKCalendar? {
        let all = store.calendars(for: .reminder).filter { $0.title == Self.listTitle }
        if let cloud = all.first(where: { $0.source?.sourceType == .calDAV || $0.source?.sourceType == .exchange }) {
            return cloud
        }
        return all.first
    }

    private func findOrCreateAgentIrisCalendarOnQueue() -> EKCalendar? {
        if let existing = findAgentIrisCalendarOnQueue() {
            return existing
        }
        let (source, _) = preferredSourceOnQueue()
        guard let targetSource = source else {
            return store.defaultCalendarForNewReminders()
        }
        let cal = EKCalendar(for: .reminder, eventStore: store)
        cal.title = Self.listTitle
        cal.source = targetSource
        cal.cgColor = CGColor(red: 0.16, green: 0.89, blue: 0.36, alpha: 1.0)
        do {
            try store.saveCalendar(cal, commit: true)
            return cal
        } catch {
            NSLog("[AgentIris] Failed creating AgentIris calendar in \(targetSource.title): \(error)")
            return store.defaultCalendarForNewReminders()
        }
    }

    private static func timeStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}

private extension DispatchQueue {
    static var isMain: Bool { Thread.isMainThread }
}

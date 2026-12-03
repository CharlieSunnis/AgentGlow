import Foundation

enum AgentLightState: String, CaseIterable, Codable {
    case idle
    case working
    case waiting
    case done
    case error
    case stalled

    var priority: Int {
        switch self {
        case .waiting: return 6   // needs the human — always wins the lamp
        case .error: return 5
        case .stalled: return 4
        case .working: return 3
        case .done: return 2
        case .idle: return 1
        }
    }

    var displayName: String {
        switch self {
        case .idle: return L10n.tr("空闲", "Idle")
        case .working: return L10n.tr("运行中", "Working")
        case .waiting: return L10n.tr("等待决策", "Needs Input")
        case .done: return L10n.tr("已完成", "Completed")
        case .error: return L10n.tr("异常", "Error")
        case .stalled: return L10n.tr("疑似卡住", "Stalled")
        }
    }
}

struct AgentSession: Identifiable {
    let id: String
    let agent: String
    let state: AgentLightState
    let detail: String
    let project: String
    let updatedAt: Date
}

final class AgentStateEngine: ObservableObject {
    @Published private(set) var effectiveState: AgentLightState = .idle
    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var lastCompletion: String = ""

    // Tunable thresholds. A heartbeat (PreToolUse / PostToolUse / AfterTool) refreshes updatedAt.
    var stallAfter: TimeInterval = 120
    var doneRetention: TimeInterval = 300
    var errorPulse: TimeInterval = 25
    var stalledRetention: TimeInterval = 3600

    private var sessionMap: [String: AgentSession] = [:]
    private var pulseUntil: [String: Date] = [:]
    private var housekeepingTimer: Timer?
    private var lastEmittedState: AgentLightState = .idle
    private var lastEmittedManual: Bool = false

    private struct StatusSnapshot {
        var sessions: [AgentSession] = []
        var pulseUntil: [String: Date] = [:]
        var lastCompletion: String = ""
        var stallAfter: TimeInterval = 120
        var doneRetention: TimeInterval = 300
        var stalledRetention: TimeInterval = 3600
    }

    private let stateLock = NSLock()
    private var snapshot = StatusSnapshot()

    var onStateChange: ((AgentLightState, Bool) -> Void)?

    private static let completionKey = "agentiris.lastCompletion"

    init() {
        let stored = UserDefaults.standard.string(forKey: Self.completionKey) ?? ""
        lastCompletion = stored
        snapshot.lastCompletion = stored
    }

    /// Computes live status JSON directly from a lock-protected snapshot without
    /// blocking on the main queue (immune to main-thread stalls or shutdown races).
    func statusJSONThreadSafe() -> String {
        stateLock.lock()
        let snap = snapshot
        stateLock.unlock()

        let now = Date()
        var liveSessions: [AgentSession] = []
        for s in snap.sessions {
            var state = s.state
            var updatedAt = s.updatedAt
            if let until = snap.pulseUntil[s.id], now >= until, state == .error {
                state = .working
                updatedAt = until
            }
            let age = now.timeIntervalSince(updatedAt)
            if state == .done && age > snap.doneRetention { continue }
            if (state == .stalled || state == .waiting) && age > snap.stalledRetention { continue }
            if state == .working && s.agent != "manual" && age > snap.stallAfter {
                state = .stalled
            }
            liveSessions.append(AgentSession(id: s.id, agent: s.agent, state: state, detail: s.detail, project: s.project, updatedAt: updatedAt))
        }

        var best: AgentLightState = .idle
        for s in liveSessions where s.state.priority > best.priority {
            best = s.state
        }

        let rows: [[String: Any]] = liveSessions.map { s in
            [
                "id": s.id,
                "agent": s.agent,
                "state": s.state.rawValue,
                "detail": s.detail,
                "project": s.project,
                "ageSeconds": max(0, Int(now.timeIntervalSince(s.updatedAt)))
            ]
        }
        let payload: [String: Any] = [
            "ok": true,
            "effectiveState": best.rawValue,
            "sessions": rows,
            "lastCompletion": snap.lastCompletion,
            "stallAfter": Int(snap.stallAfter)
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return #"{"ok":true,"effectiveState":"idle","sessions":[]}"#
    }

    /// Triggers an asynchronous main-queue recompute so UI/driver stay fresh without
    /// ever blocking the HTTP network queue.
    func snapshotNow() {
        if Thread.isMainThread {
            recompute()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.recompute()
            }
        }
    }

    func report(agent: String, state: AgentLightState, sessionId: String = "default", detail: String = "", project: String = "") {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let clean = sessionId.isEmpty ? "default" : sessionId
            let key = "\(agent):\(clean)"
            let now = Date()
            let existingProject = self.sessionMap[key]?.project ?? ""
            let resolvedProject = project.isEmpty ? existingProject : project

            switch state {
            case .idle:
                self.sessionMap.removeValue(forKey: key)
                self.pulseUntil.removeValue(forKey: key)
            case .working:
                // Any working report is also a liveness heartbeat.
                self.sessionMap[key] = AgentSession(id: key, agent: agent, state: .working, detail: detail, project: resolvedProject, updatedAt: now)
                self.pulseUntil.removeValue(forKey: key)
            case .waiting:
                // Waiting for human approval stays active until the user responds (or long abandonment timeout).
                self.sessionMap[key] = AgentSession(id: key, agent: agent, state: .waiting, detail: detail, project: resolvedProject, updatedAt: now)
                self.pulseUntil.removeValue(forKey: key)
            case .error:
                // Transient error alert: pulses for errorPulse seconds before falling back to working.
                self.sessionMap[key] = AgentSession(id: key, agent: agent, state: .error, detail: detail, project: resolvedProject, updatedAt: now)
                self.pulseUntil[key] = now.addingTimeInterval(self.errorPulse)
            case .done:
                self.sessionMap[key] = AgentSession(id: key, agent: agent, state: .done, detail: detail, project: resolvedProject, updatedAt: now)
                self.pulseUntil.removeValue(forKey: key)
                let label = resolvedProject.isEmpty ? clean : resolvedProject
                let summary = "\(agent) · \(label) · \(Self.stamp(now))"
                self.lastCompletion = summary
                UserDefaults.standard.set(summary, forKey: Self.completionKey)
            case .stalled:
                self.sessionMap[key] = AgentSession(id: key, agent: agent, state: .stalled, detail: detail, project: resolvedProject, updatedAt: now)
                self.pulseUntil.removeValue(forKey: key)
            }

            self.recompute()
            self.updateHousekeepingTimer()
        }
    }

    func clearAll() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sessionMap.removeAll()
            self.pulseUntil.removeAll()
            self.recompute()
            self.updateHousekeepingTimer()
        }
    }

    func clearAgent(_ agent: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let keys = self.sessionMap.filter { $0.value.agent == agent }.map { $0.key }
            guard !keys.isEmpty else { return }
            for k in keys {
                self.sessionMap.removeValue(forKey: k)
                self.pulseUntil.removeValue(forKey: k)
            }
            self.recompute()
            self.updateHousekeepingTimer()
        }
    }

    func clearDoneSessions() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let before = self.sessionMap.count
            self.sessionMap = self.sessionMap.filter { $0.value.state != .done }
            if self.sessionMap.count != before {
                self.recompute()
                self.updateHousekeepingTimer()
            }
        }
    }

    private func updateHousekeepingTimer() {
        if sessionMap.isEmpty {
            housekeepingTimer?.invalidate()
            housekeepingTimer = nil
            return
        }
        guard housekeepingTimer == nil else { return }
        housekeepingTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.recompute()
            if self.sessionMap.isEmpty {
                self.housekeepingTimer?.invalidate()
                self.housekeepingTimer = nil
            }
        }
    }

    private func recompute() {
        let now = Date()

        // 1. Expire transient error pulses back to working with a fresh heartbeat window.
        for (k, until) in pulseUntil where now >= until {
            pulseUntil.removeValue(forKey: k)
            if let s = sessionMap[k], s.state == .error {
                sessionMap[k] = AgentSession(id: s.id, agent: s.agent, state: .working, detail: s.detail, project: s.project, updatedAt: now)
            }
        }

        // 2. Retention and liveness. Silent working sessions become .stalled; manual previews stay intact.
        for (k, s) in sessionMap {
            let age = now.timeIntervalSince(s.updatedAt)
            if s.state == .done && age > doneRetention {
                sessionMap.removeValue(forKey: k)
                pulseUntil.removeValue(forKey: k)
            } else if (s.state == .stalled || s.state == .waiting) && age > stalledRetention {
                sessionMap.removeValue(forKey: k)
                pulseUntil.removeValue(forKey: k)
            } else if s.state == .working && s.agent != "manual" && age > stallAfter {
                sessionMap[k] = AgentSession(id: s.id, agent: s.agent, state: .stalled, detail: s.detail, project: s.project, updatedAt: s.updatedAt)
            }
        }

        let sorted = sessionMap.values.sorted { $0.updatedAt > $1.updatedAt }
        self.sessions = sorted

        var best: AgentLightState = .idle
        for s in sorted where s.state.priority > best.priority {
            best = s.state
        }

        let hasManual = sorted.contains { $0.agent == "manual" }
        if self.effectiveState != best {
            self.effectiveState = best
        }

        stateLock.lock()
        snapshot = StatusSnapshot(
            sessions: sorted,
            pulseUntil: pulseUntil,
            lastCompletion: lastCompletion,
            stallAfter: stallAfter,
            doneRetention: doneRetention,
            stalledRetention: stalledRetention
        )
        stateLock.unlock()

        if best != lastEmittedState || hasManual != lastEmittedManual {
            lastEmittedState = best
            lastEmittedManual = hasManual
            onStateChange?(best, hasManual)
        }
    }

    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f.string(from: date)
    }
}

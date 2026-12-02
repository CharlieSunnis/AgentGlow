import Foundation

enum AgentLightState: String, CaseIterable, Codable {
    case idle
    case working
    case waiting
    case done
    case error

    var priority: Int {
        switch self {
        case .error: return 4
        case .waiting: return 3
        case .working: return 2
        case .done: return 1
        case .idle: return 0
        }
    }

    var displayName: String {
        switch self {
        case .idle: return "空闲"
        case .working: return "运行中"
        case .waiting: return "等待决策"
        case .done: return "已完成"
        case .error: return "异常"
        }
    }
}

struct AgentSession: Identifiable {
    let id: String
    let agent: String
    let state: AgentLightState
    let detail: String
    let updatedAt: Date
}

final class AgentStateEngine: ObservableObject {
    @Published private(set) var effectiveState: AgentLightState = .idle
    @Published private(set) var sessions: [AgentSession] = []

    private var sessionMap: [String: AgentSession] = [:]
    private var housekeepingTimer: Timer?
    private var lastEmittedState: AgentLightState = .idle
    private var lastEmittedManual: Bool = false

    private let stateLock = NSLock()
    private var threadSafeRawState: String = AgentLightState.idle.rawValue

    var onStateChange: ((AgentLightState, Bool) -> Void)?

    func currentStateRawThreadSafe() -> String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return threadSafeRawState
    }

    func report(agent: String, state: AgentLightState, sessionId: String = "default", detail: String = "") {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let cleanSession = sessionId.isEmpty ? "default" : sessionId
            let key = "\(agent):\(cleanSession)"
            let now = Date()

            if state == .idle {
                self.sessionMap.removeValue(forKey: key)
            } else {
                self.sessionMap[key] = AgentSession(
                    id: key,
                    agent: agent,
                    state: state,
                    detail: detail,
                    updatedAt: now
                )
            }

            self.recompute()
            self.updateHousekeepingTimer()
        }
    }

    func clearAll() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.sessionMap.removeAll()
            self.recompute()
            self.updateHousekeepingTimer()
        }
    }

    func clearDoneSessions() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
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
            guard let self = self else { return }
            self.recompute()
            if self.sessionMap.isEmpty {
                self.housekeepingTimer?.invalidate()
                self.housekeepingTimer = nil
            }
        }
    }

    private func recompute() {
        let now = Date()
        for (k, s) in sessionMap {
            let age = now.timeIntervalSince(s.updatedAt)
            if s.state == .done && age > 60 {
                sessionMap.removeValue(forKey: k)
            } else if age > 900 {
                // Auto-expire abandoned sessions after 15 minutes
                sessionMap.removeValue(forKey: k)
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
        threadSafeRawState = best.rawValue
        stateLock.unlock()

        // Only notify driver when effective state or preview mode actually changes,
        // so repeated PreInvocation/PreToolUse hooks never interrupt an ongoing LED heartbeat cycle.
        if best != lastEmittedState || hasManual != lastEmittedManual {
            lastEmittedState = best
            lastEmittedManual = hasManual
            onStateChange?(best, hasManual)
        }
    }
}

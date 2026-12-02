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
        case .idle: return "空闲 (原生充电灯)"
        case .working: return "运行中"
        case .waiting: return "等待决策"
        case .done: return "任务完成"
        case .error: return "异常报错"
        }
    }

    var macRhythm: String {
        switch self {
        case .idle: return "归还原生充电指示灯 (0x00)"
        case .working: return "绿色双闪心跳（示意合盖运行中）"
        case .waiting: return "绿色轻快三连闪（示意快速决策）"
        case .done: return "绿 ↔ 橙 慢速交替（示意靠近验收）"
        case .error: return "橙 ↔ 绿 快速交替（高优先警报）"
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

struct AgentEventLog: Identifiable {
    let id = UUID()
    let timestamp: Date
    let agent: String
    let sessionId: String
    let state: AgentLightState
    let detail: String
}

final class AgentStateEngine: ObservableObject {
    @Published private(set) var effectiveState: AgentLightState = .idle
    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var logs: [AgentEventLog] = []

    private var sessionMap: [String: AgentSession] = [:]
    private var expireTimer: Timer?
    var onStateChange: ((AgentLightState, Bool) -> Void)?

    func report(agent: String, state: AgentLightState, sessionId: String = "default", detail: String = "") {
        DispatchQueue.main.async {
            let key = "\(agent):\(sessionId)"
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

            self.logs.insert(
                AgentEventLog(
                    timestamp: now,
                    agent: agent,
                    sessionId: sessionId,
                    state: state,
                    detail: detail
                ),
                at: 0
            )
            if self.logs.count > 40 {
                self.logs.removeLast(self.logs.count - 40)
            }

            self.recompute()
            self.scheduleExpiry()
        }
    }

    func clearAll() {
        DispatchQueue.main.async {
            self.sessionMap.removeAll()
            self.recompute()
        }
    }

    func clearDoneSessions() {
        DispatchQueue.main.async {
            let before = self.sessionMap.count
            self.sessionMap = self.sessionMap.filter { $0.value.state != .done }
            if self.sessionMap.count != before {
                self.recompute()
            }
        }
    }

    private func scheduleExpiry() {
        expireTimer?.invalidate()
        expireTimer = Timer.scheduledTimer(withTimeInterval: 61, repeats: false) { [weak self] _ in
            self?.recompute()
        }
    }

    private func recompute() {
        let now = Date()
        for (k, s) in sessionMap {
            let age = now.timeIntervalSince(s.updatedAt)
            if s.state == .done && age > 60 {
                sessionMap.removeValue(forKey: k)
            } else if age > 1800 {
                sessionMap.removeValue(forKey: k)
            }
        }

        let sorted = sessionMap.values.sorted { $0.updatedAt > $1.updatedAt }
        self.sessions = sorted

        var best: AgentLightState = .idle
        for s in sorted {
            if s.state.priority > best.priority {
                best = s.state
            }
        }

        let hasManual = sorted.contains { $0.agent == "manual" }
        self.effectiveState = best
        self.onStateChange?(best, hasManual)
    }
}

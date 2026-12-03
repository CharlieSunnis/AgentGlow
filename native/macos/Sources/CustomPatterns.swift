import Combine
import Foundation

// MARK: - Calibrated Apple MagSafe 3 Optical Constants

/// Physical optical transition constants calibrated to real Apple MagSafe 3 cable LEDs.
/// Every hardware step duration is enforced >= 0.35s so two-phase fade-out + fade-in
/// (0.12s + 0.17s = 0.29s) always completes cleanly without SMC frame drops.
enum MagSafeOptics {
    static let minStepDuration: Double = 0.35
    static let maxStepDuration: Double = 3.00
    static let durationIncrement: Double = 0.05

    static let fadeOutToDark: Double = 0.17
    static let twoPhaseFadeOut: Double = 0.11
    static let twoPhaseSwitchDelay: Double = 0.12
    static let fadeInFromDark: Double = 0.17

    static let maxStepsPerPattern: Int = 8
}

// MARK: - Editable Pattern Step & Presets

struct LedPatternStep: Identifiable, Codable, Equatable {
    let id: UUID
    var color: MagSafeColor
    var duration: Double

    init(id: UUID = UUID(), color: MagSafeColor, duration: Double) {
        self.id = id
        self.color = (color == .system) ? .green : color
        self.duration = Self.clampDuration(duration)
    }

    static func clampDuration(_ raw: Double) -> Double {
        let clamped = min(MagSafeOptics.maxStepDuration, max(MagSafeOptics.minStepDuration, raw))
        return (clamped * 100.0).rounded() / 100.0
    }
}

struct LedPatternPreset: Identifiable {
    let id: String
    let zhName: String
    let enName: String
    let steps: [(MagSafeColor, Double)]

    var name: String { L10n.tr(zhName, enName) }
}

// MARK: - Native macOS MagSafe Conflict Analyzer

enum PatternConflictSeverity {
    case warning
    case caution
}

struct PatternConflict: Identifiable, Equatable {
    let id: String
    let severity: PatternConflictSeverity
    let zhMessage: String
    let enMessage: String

    var message: String { L10n.tr(zhMessage, enMessage) }
}

enum PatternConflictAnalyzer {
    /// Analyzes a custom pattern for collisions with native macOS MagSafe 3 charging
    /// / fault LED signals and duplicate rhythms across other Agent states.
    static func analyze(
        steps: [LedPatternStep],
        for state: AgentLightState,
        allPatterns: [AgentLightState: [LedPatternStep]]
    ) -> [PatternConflict] {
        var conflicts: [PatternConflict] = []
        guard !steps.isEmpty else { return conflicts }

        let colors = Set(steps.map(\.color))
        let hasGreen = colors.contains(.green)
        let hasOrange = colors.contains(.orange)
        let hasOff = colors.contains(.off)

        // 1. All-dark pattern (no visible light)
        if !hasGreen && !hasOrange {
            conflicts.append(PatternConflict(
                id: "all-off",
                severity: .warning,
                zhMessage: "当前全部为熄灭，指示灯不会亮起，无法起到状态提醒作用。",
                enMessage: "All steps are off — the LED will stay completely dark."
            ))
            return conflicts
        }

        // 2. Solid Green -> collides with macOS native "Fully Charged" solid green LED
        if hasGreen && !hasOrange && !hasOff {
            conflicts.append(PatternConflict(
                id: "native-solid-green",
                severity: .warning,
                zhMessage: "可能与 macOS 原生「已充满电（常亮绿灯）」冲突，建议加入熄灭间隔或橙色交替。",
                enMessage: "Conflicts with macOS native Solid Green (Fully Charged). Add an off gap or alternate colors."
            ))
        }

        // 3. Solid Orange -> collides with macOS native "Charging" solid amber LED
        if hasOrange && !hasGreen && !hasOff {
            conflicts.append(PatternConflict(
                id: "native-solid-orange",
                severity: .warning,
                zhMessage: "可能与 macOS 原生「正在充电（常亮橙灯）」冲突，建议加入熄灭间隔或绿色交替。",
                enMessage: "Conflicts with macOS native Solid Amber (Charging). Add an off gap or mix in green."
            ))
        }

        // 4. Pure Amber Blink (orange + off, no green) -> collides with macOS native MagSafe charger fault blink
        if hasOrange && !hasGreen && hasOff {
            conflicts.append(PatternConflict(
                id: "native-amber-fault",
                severity: .warning,
                zhMessage: "可能与 macOS 原生「MagSafe 充电器/电源故障（纯橙色闪烁）」混淆，建议加入绿色拍位区分。",
                enMessage: "Mimics macOS native MagSafe amber fault blink (power error). Add a green beat to distinguish it."
            ))
        }

        // 5. Duplicate pattern with another editable Agent state
        let signature = normalizedSignature(steps)
        for other in PatternStore.editableStates where other != state {
            if let otherSteps = allPatterns[other], normalizedSignature(otherSteps) == signature {
                let otherZh = stateLabelZh(other)
                let otherEn = stateLabelEn(other)
                conflicts.append(PatternConflict(
                    id: "dup-\(other.rawValue)",
                    severity: .caution,
                    zhMessage: "当前闪烁模式与「\(otherZh)」完全相同，合盖时可能难以区分。",
                    enMessage: "Identical to '\(otherEn)' — these two states will look the same."
                ))
                break
            }
        }

        return conflicts
    }

    private static func normalizedSignature(_ steps: [LedPatternStep]) -> String {
        steps.map { "\($0.color.rawValue):\(Int(($0.duration * 100).rounded()))" }.joined(separator: ",")
    }

    private static func stateLabelZh(_ state: AgentLightState) -> String {
        switch state {
        case .idle: return "空闲"
        case .working: return "运行中"
        case .waiting: return "等待决策"
        case .done: return "已完成"
        case .error: return "异常"
        case .stalled: return "疑似卡住"
        }
    }

    private static func stateLabelEn(_ state: AgentLightState) -> String {
        switch state {
        case .idle: return "Idle"
        case .working: return "Working"
        case .waiting: return "Needs Input"
        case .done: return "Completed"
        case .error: return "Error"
        case .stalled: return "Stalled"
        }
    }
}

// MARK: - Persistent Custom Pattern Store

final class PatternStore: ObservableObject {
    static let shared = PatternStore()
    static let editableStates: [AgentLightState] = [.working, .waiting, .done, .error, .stalled]

    private static let storageKey = "agentiris.customPatterns.v1"

    static let presets: [LedPatternPreset] = [
        LedPatternPreset(
            id: "heartbeat",
            zhName: "绿双闪",
            enName: "Heartbeat",
            steps: [(.green, 0.42), (.off, 0.38), (.green, 0.42), (.off, 1.80)]
        ),
        LedPatternPreset(
            id: "triple",
            zhName: "绿三连闪",
            enName: "Triple",
            steps: [(.green, 0.38), (.off, 0.35), (.green, 0.38), (.off, 0.35), (.green, 0.38), (.off, 1.40)]
        ),
        LedPatternPreset(
            id: "slow-alt",
            zhName: "绿橙慢交",
            enName: "Slow Alt",
            steps: [(.green, 1.10), (.orange, 1.10)]
        ),
        LedPatternPreset(
            id: "fast-alt",
            zhName: "橙绿快交",
            enName: "Fast Alt",
            steps: [(.orange, 0.45), (.green, 0.45)]
        ),
        LedPatternPreset(
            id: "amber-green-pause",
            zhName: "橙绿停顿",
            enName: "Warn Beat",
            steps: [(.orange, 0.45), (.off, 0.38), (.green, 0.45), (.off, 1.80)]
        )
    ]

    @Published private(set) var patterns: [AgentLightState: [LedPatternStep]]
    var onPatternsChanged: (([AgentLightState: [(MagSafeColor, Double)]]) -> Void)?

    private init() {
        var loaded = Self.defaultStepMap()
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: [LedPatternStep]].self, from: data) {
            for state in Self.editableStates {
                if let saved = decoded[state.rawValue], !saved.isEmpty {
                    let sanitized = saved.prefix(MagSafeOptics.maxStepsPerPattern).map {
                        LedPatternStep(id: $0.id, color: $0.color, duration: $0.duration)
                    }
                    loaded[state] = sanitized
                }
            }
        }
        self.patterns = loaded
    }

    static func defaultStepMap() -> [AgentLightState: [LedPatternStep]] {
        var map: [AgentLightState: [LedPatternStep]] = [:]
        for state in editableStates {
            let raw = MagSafeDriver.defaultPatterns[state] ?? [(.green, 0.50), (.off, 0.50)]
            map[state] = raw.map { LedPatternStep(color: $0.0, duration: $0.1) }
        }
        return map
    }

    func steps(for state: AgentLightState) -> [LedPatternStep] {
        patterns[state] ?? Self.defaultStepMap()[state] ?? [LedPatternStep(color: .green, duration: 0.50)]
    }

    func driverPatternMap() -> [AgentLightState: [(MagSafeColor, Double)]] {
        var out: [AgentLightState: [(MagSafeColor, Double)]] = [.idle: [(.system, 1.5)]]
        for state in Self.editableStates {
            out[state] = steps(for: state).map { ($0.color, $0.duration) }
        }
        return out
    }

    func isCustomized(_ state: AgentLightState) -> Bool {
        let current = steps(for: state)
        let def = MagSafeDriver.defaultPatterns[state] ?? []
        guard current.count == def.count else { return true }
        for (a, b) in zip(current, def) {
            if a.color != b.0 || abs(a.duration - b.1) > 0.005 {
                return true
            }
        }
        return false
    }

    func conflicts(for state: AgentLightState) -> [PatternConflict] {
        PatternConflictAnalyzer.analyze(steps: steps(for: state), for: state, allPatterns: patterns)
    }

    func updateSteps(_ next: [LedPatternStep], for state: AgentLightState) {
        guard Self.editableStates.contains(state), !next.isEmpty else { return }
        let sanitized = Array(next.prefix(MagSafeOptics.maxStepsPerPattern)).map {
            LedPatternStep(id: $0.id, color: $0.color, duration: $0.duration)
        }
        patterns[state] = sanitized
        saveAndNotify()
    }

    func applyPreset(_ preset: LedPatternPreset, to state: AgentLightState) {
        let next = preset.steps.map { LedPatternStep(color: $0.0, duration: $0.1) }
        updateSteps(next, for: state)
    }

    func resetState(_ state: AgentLightState) {
        guard let raw = MagSafeDriver.defaultPatterns[state] else { return }
        patterns[state] = raw.map { LedPatternStep(color: $0.0, duration: $0.1) }
        saveAndNotify()
    }

    func resetAll() {
        patterns = Self.defaultStepMap()
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
        onPatternsChanged?(driverPatternMap())
    }

    private func saveAndNotify() {
        var encoded: [String: [LedPatternStep]] = [:]
        for state in Self.editableStates {
            if isCustomized(state) {
                encoded[state.rawValue] = steps(for: state)
            }
        }
        if encoded.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        } else if let data = try? JSONEncoder().encode(encoded) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
        onPatternsChanged?(driverPatternMap())
    }
}

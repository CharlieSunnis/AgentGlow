import Foundation

/// Watches WorkBuddy Desktop's own session transcript for write activity.
/// The desktop app has no hooks API, but every tool call / model turn appends
/// to the active session .jsonl. A growing transcript means "agent is working";
/// no growth for `idleAfter` seconds means the turn ended.
///
/// This is intentionally a separate agent session (`workbuddy-desktop`) so it
/// coexists with the WorkBuddy Code CLI hook integration.
final class WorkBuddyDesktopProbe {
    private let engine: AgentStateEngine
    private let probeQueue = DispatchQueue(label: "com.agentglow.workbuddy-probe", qos: .utility)
    private var timer: Timer?
    private var lastSize: [String: UInt64] = [:]
    private var lastChange: [String: Date] = [:]
    private var isWorking = false
    private var lastHeartbeat: Date = .distantPast
    private var initializedBaseline = false

    private let home: String
    private let idleAfter: TimeInterval = 20
    private let heartbeatInterval: TimeInterval = 30
    private let session = "desktop"

    private lazy var projectsRoot: String = "\(home)/.workbuddy/projects"

    static func isInstalled(home: String = NSHomeDirectory()) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "\(home)/.workbuddy")
            || fm.fileExists(atPath: "/Applications/WorkBuddy.app")
            || fm.fileExists(atPath: "\(home)/Applications/WorkBuddy.app")
    }

    init(engine: AgentStateEngine, home: String = NSHomeDirectory()) {
        self.engine = engine
        self.home = home
    }

    func start() {
        guard timer == nil, Self.isInstalled(home: home) else { return }
        probeQueue.async { [weak self] in
            self?.refreshBaselineOnQueue()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.probeQueue.async { [weak self] in
                self?.tickOnQueue()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        probeQueue.async { [weak self] in
            guard let self else { return }
            self.isWorking = false
            self.lastHeartbeat = .distantPast
            self.initializedBaseline = false
            self.lastSize.removeAll()
            self.lastChange.removeAll()
        }
    }

    private func refreshBaselineOnQueue() {
        let now = Date()
        for f in transcriptFiles() {
            if let size = size(of: f) {
                lastSize[f] = size
                lastChange[f] = now
            }
        }
        initializedBaseline = true
    }

    /// Scan every project dir and filter by each FILE's mtime. Filtering by the
    /// parent directory's mtime fails because appending to an existing .jsonl
    /// does not update the directory entry.
    private func transcriptFiles() -> [String] {
        let fm = FileManager.default
        var result: [String] = []
        let cutoff = Date().addingTimeInterval(-900)
        guard let dirs = try? fm.contentsOfDirectory(atPath: projectsRoot) else { return result }
        for dir in dirs {
            let path = "\(projectsRoot)/\(dir)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let files = try? fm.contentsOfDirectory(atPath: path) else { continue }
            for file in files where file.hasSuffix(".jsonl") {
                let full = "\(path)/\(file)"
                guard let attrs = try? fm.attributesOfItem(atPath: full),
                      let mtime = attrs[.modificationDate] as? Date, mtime > cutoff else { continue }
                result.append(full)
            }
        }
        return result
    }

    private func size(of path: String) -> UInt64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let n = attrs[.size] as? NSNumber else { return nil }
        return n.uint64Value
    }

    private func tickOnQueue() {
        if !initializedBaseline {
            refreshBaselineOnQueue()
            return
        }

        let now = Date()
        let activeFiles = transcriptFiles()
        let activeSet = Set(activeFiles)
        var anyGrowing = false

        for file in activeFiles {
            guard let current = size(of: file) else { continue }
            if let previous = lastSize[file] {
                if current != previous {
                    // Size may also shrink when WorkBuddy compacts/rotates a long transcript.
                    lastSize[file] = current
                    lastChange[file] = now
                    anyGrowing = true
                }
            } else {
                // Brand new session transcript created while running counts as activity.
                lastSize[file] = current
                lastChange[file] = now
                anyGrowing = true
            }
        }

        // Prune stale entries outside the active window so memory stays bounded.
        for key in Array(lastSize.keys) where !activeSet.contains(key) {
            lastSize.removeValue(forKey: key)
            lastChange.removeValue(forKey: key)
        }

        if anyGrowing {
            // Always send periodic heartbeats so long runs (>120s) are never falsely marked stalled.
            if !isWorking || now.timeIntervalSince(lastHeartbeat) >= heartbeatInterval {
                isWorking = true
                lastHeartbeat = now
                engine.report(agent: "workbuddy-desktop", state: .working,
                              sessionId: session, detail: L10n.tr("桌面版会话活跃", "Desktop session active"))
            }
            return
        }

        let newestChange = lastChange.values.max() ?? .distantPast
        let quiet = now.timeIntervalSince(newestChange)
        if isWorking && quiet >= idleAfter {
            isWorking = false
            lastHeartbeat = .distantPast
            engine.report(agent: "workbuddy-desktop", state: .done,
                          sessionId: session, detail: L10n.tr("桌面版本轮结束", "Desktop turn completed"))
        }
    }
}

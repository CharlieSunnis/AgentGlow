import AppKit
import Foundation

/// Lightweight, zero-dependency GitHub Releases update checker.
/// Checks at most once per 24 hours silently in the background; never shows intrusive popups.
final class ReleaseUpdateChecker: ObservableObject {
    @Published private(set) var availableVersion: String?
    @Published private(set) var releaseURL: URL?

    private let repoSlug = "CharlieSunnis/AgentIris"
    private let lastCheckKey = "agentiris.update.lastCheckAt"
    private let checkInterval: TimeInterval = 24 * 3600
    private var isChecking: Bool = false

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    func checkIfDue(force: Bool = false) {
        guard !isChecking else { return }
        if !force,
           let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date,
           Date().timeIntervalSince(last) < checkInterval {
            return
        }
        guard let url = URL(string: "https://api.github.com/repos/\(repoSlug)/releases/latest") else { return }

        isChecking = true
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8.0)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("AgentIris/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isChecking = false
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let data,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rawTag = obj["tag_name"] as? String else {
                    return
                }
                UserDefaults.standard.set(Date(), forKey: self.lastCheckKey)
                let latest = rawTag.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "^v", with: "", options: .regularExpression)
                let htmlStr = (obj["html_url"] as? String) ?? "https://github.com/\(self.repoSlug)/releases/latest"
                if Self.isVersion(latest, newerThan: self.currentVersion) {
                    self.availableVersion = latest
                    self.releaseURL = URL(string: htmlStr)
                } else {
                    self.availableVersion = nil
                    self.releaseURL = nil
                }
            }
        }.resume()
    }

    func openReleasePage() {
        let target = releaseURL ?? URL(string: "https://github.com/\(repoSlug)/releases/latest")
        if let target {
            NSWorkspace.shared.open(target)
        }
    }

    private static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb }
        }
        return false
    }
}

import Combine
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHans
    case en

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return L10n.tr("跟随系统", "System")
        case .zhHans: return "中文"
        case .en: return "English"
        }
    }
}

final class L10n: ObservableObject {
    static let shared = L10n()

    private static let storageKey = "agentiris.language"

    @Published var preference: AppLanguage {
        didSet {
            UserDefaults.standard.set(preference.rawValue, forKey: Self.storageKey)
        }
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: Self.storageKey) ?? AppLanguage.system.rawValue
        self.preference = AppLanguage(rawValue: raw) ?? .system
    }

    var isChinese: Bool {
        switch preference {
        case .zhHans:
            return true
        case .en:
            return false
        case .system:
            guard let primary = Locale.preferredLanguages.first?.lowercased() else { return false }
            return primary.hasPrefix("zh")
        }
    }

    static func tr(_ zh: String, _ en: String) -> String {
        shared.isChinese ? zh : en
    }
}

import Combine
import Foundation
import SwiftUI

public enum AppLanguage: String, CaseIterable, Identifiable {
    case vietnamese = "vi"
    case english = "en"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vietnamese: return "Tiếng Việt"
        case .english: return "English"
        }
    }
}

public final class LanguageManager: ObservableObject {
    public static let shared = LanguageManager()

    private static let storageKey = "com.khang.filmapp.language"

    @Published public var current: AppLanguage {
        didSet {
            UserDefaults.standard.set(current.rawValue, forKey: Self.storageKey)
        }
    }

    public init(userDefaults: UserDefaults = .standard) {
        if let saved = userDefaults.string(forKey: Self.storageKey),
           let lang = AppLanguage(rawValue: saved) {
            self.current = lang
        } else {
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "vi"
            self.current = preferred.hasPrefix("en") ? .english : .vietnamese
        }
    }

    public func string(_ key: String) -> String {
        if let path = Bundle.main.path(forResource: current.rawValue, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            let value = bundle.localizedString(forKey: key, value: nil, table: nil)
            if value != key {
                return value
            }
        }
        return Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
}

import Foundation
import CoreFoundation
import Observation

@MainActor
@Observable
final class AppPreferences {
    enum StorageKey {
        static let preferredReportCurrency = "preferredReportCurrency"
        static let cloudAnalysisConsent = "cloudAnalysisConsent"
        static let launchAtLoginPreference = "launchAtLoginPreference"
    }

    var preferredReportCurrency: Currency {
        didSet {
            defaults.set(
                preferredReportCurrency.rawValue,
                forKey: StorageKey.preferredReportCurrency
            )
        }
    }

    var cloudAnalysisConsent: Bool {
        didSet {
            defaults.set(cloudAnalysisConsent, forKey: StorageKey.cloudAnalysisConsent)
        }
    }

    var launchAtLoginPreference: Bool {
        didSet {
            defaults.set(
                launchAtLoginPreference,
                forKey: StorageKey.launchAtLoginPreference
            )
        }
    }

    var analyticsSharing: Bool { false }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedCurrency = defaults.string(forKey: StorageKey.preferredReportCurrency)
        if let storedCurrency, let currency = Currency(rawValue: storedCurrency) {
            preferredReportCurrency = currency
        } else {
            preferredReportCurrency = .cny
            if storedCurrency != nil {
                defaults.set(Currency.cny.rawValue, forKey: StorageKey.preferredReportCurrency)
            }
        }
        cloudAnalysisConsent = Self.strictBoolean(
            defaults: defaults,
            key: StorageKey.cloudAnalysisConsent
        )
        launchAtLoginPreference = Self.strictBoolean(
            defaults: defaults,
            key: StorageKey.launchAtLoginPreference
        )
    }

    func reset() {
        preferredReportCurrency = .cny
        cloudAnalysisConsent = false
        launchAtLoginPreference = false
    }

    private static func strictBoolean(defaults: UserDefaults, key: String) -> Bool {
        guard let storedValue = defaults.object(forKey: key) else {
            return false
        }
        guard CFGetTypeID(storedValue as CFTypeRef) == CFBooleanGetTypeID(),
              let number = storedValue as? NSNumber else {
            defaults.removeObject(forKey: key)
            defaults.set(false, forKey: key)
            return false
        }
        return number.boolValue
    }
}

import Foundation
import CoreFoundation
import Observation

@MainActor
@Observable
final class AppPreferences {
    enum StorageKey {
        static let preferredReportCurrency = "preferredReportCurrency"
        static let legacyCloudAnalysisConsent = "cloudAnalysisConsent"
        static let launchAtLoginPreference = "launchAtLoginPreference"
        static let onboardingCompleted = "onboardingCompleted"
    }

    var preferredReportCurrency: Currency {
        didSet {
            defaults.set(
                preferredReportCurrency.rawValue,
                forKey: StorageKey.preferredReportCurrency
            )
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

    private(set) var hasCompletedOnboarding: Bool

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
        defaults.removeObject(forKey: StorageKey.legacyCloudAnalysisConsent)
        launchAtLoginPreference = Self.strictBoolean(
            defaults: defaults,
            key: StorageKey.launchAtLoginPreference
        )
        hasCompletedOnboarding = Self.strictBoolean(
            defaults: defaults,
            key: StorageKey.onboardingCompleted
        )
    }

    func completeOnboarding() {
        hasCompletedOnboarding = true
        defaults.set(true, forKey: StorageKey.onboardingCompleted)
    }

    @discardableResult
    func adoptExistingLedgerIfNeeded(_ snapshot: LedgerSnapshot) -> Bool {
        guard !hasCompletedOnboarding,
              snapshot.onboardingProgress == nil else {
            return false
        }
        let hasExistingState =
            snapshot.revision > 0
            || !snapshot.portfolio.assets.isEmpty
            || !snapshot.portfolio.liabilities.isEmpty
            || !snapshot.portfolio.valuations.isEmpty
            || snapshot.analysisInputState != .empty
            || snapshot.importHistory != .empty
        guard hasExistingState else { return false }
        completeOnboarding()
        return true
    }

    func reset() {
        preferredReportCurrency = .cny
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

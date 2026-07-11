import CoreFoundation
import Foundation
import Observation

@MainActor
@Observable
final class ReminderPreferences {
    enum StorageKey {
        static let systemNotificationsEnabled = "reminders.systemNotificationsEnabled"
        static let deliveryHour = "reminders.deliveryHour"
    }

    var systemNotificationsEnabled: Bool {
        didSet {
            defaults.set(
                systemNotificationsEnabled,
                forKey: StorageKey.systemNotificationsEnabled
            )
        }
    }

    var deliveryHour: Int {
        didSet {
            let normalized = (0...23).contains(deliveryHour) ? deliveryHour : 9
            if deliveryHour != normalized {
                deliveryHour = normalized
                return
            }
            defaults.set(deliveryHour, forKey: StorageKey.deliveryHour)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        systemNotificationsEnabled = Self.strictBoolean(
            defaults,
            key: StorageKey.systemNotificationsEnabled
        )
        let storedHour = defaults.object(forKey: StorageKey.deliveryHour)
        deliveryHour = Self.validHour(storedHour) ?? 9
        defaults.set(deliveryHour, forKey: StorageKey.deliveryHour)
    }

    private static func strictBoolean(_ defaults: UserDefaults, key: String) -> Bool {
        guard let stored = defaults.object(forKey: key) else { return false }
        guard CFGetTypeID(stored as CFTypeRef) == CFBooleanGetTypeID(),
              let number = stored as? NSNumber else {
            defaults.removeObject(forKey: key)
            defaults.set(false, forKey: key)
            return false
        }
        return number.boolValue
    }

    private static func validHour(_ stored: Any?) -> Int? {
        guard let stored,
              CFGetTypeID(stored as CFTypeRef) != CFBooleanGetTypeID(),
              let number = stored as? NSNumber else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value.rounded() == value,
              let hour = Int(exactly: value), (0...23).contains(hour) else {
            return nil
        }
        return hour
    }
}

import Foundation
import Observation

final class CloudAdvisorProviderSelectionState: @unchecked Sendable {
    private let lock = NSLock()
    private var value: CloudAdvisorProviderID?

    init(_ value: CloudAdvisorProviderID?) {
        self.value = value
    }

    func selectedProvider() -> CloudAdvisorProviderID? {
        lock.withLock { value }
    }

    func setSelectedProvider(_ value: CloudAdvisorProviderID?) {
        lock.withLock { self.value = value }
    }
}

@MainActor
@Observable
final class CloudAdvisorProviderPreferences {
    enum StorageKey {
        static let selectedProvider = "advisor.cloud.selectedProvider"
        static let useConfirmations = "advisor.cloud.providerUseConfirmations"
    }

    private(set) var selectedProvider: CloudAdvisorProviderID?

    @ObservationIgnored let selectionState: CloudAdvisorProviderSelectionState
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var confirmations:
        [CloudAdvisorProviderID: CloudAdvisorProviderUseConfirmation]

    init(
        defaults: UserDefaults = .standard,
        defaultSelection: CloudAdvisorProviderID? = nil
    ) {
        self.defaults = defaults
        let resolvedSelection = Self.restoreSelection(
            from: defaults,
            defaultSelection: defaultSelection
        )
        selectedProvider = resolvedSelection
        selectionState = CloudAdvisorProviderSelectionState(resolvedSelection)
        confirmations = Self.restoreConfirmations(from: defaults)
        persistConfirmations()
    }

    func select(_ providerID: CloudAdvisorProviderID?) {
        selectedProvider = providerID
        selectionState.setSelectedProvider(providerID)
        if let providerID {
            defaults.set(providerID.rawValue, forKey: StorageKey.selectedProvider)
        } else {
            defaults.removeObject(forKey: StorageKey.selectedProvider)
        }
    }

    func hasCurrentUseConfirmation(for providerID: CloudAdvisorProviderID) -> Bool {
        confirmations[providerID]?.isCurrent == true
    }

    func confirmUse(of providerID: CloudAdvisorProviderID, at date: Date = Date()) {
        guard BusinessDateValidator.isSupportedUTCInstant(date) else { return }
        confirmations[providerID] = CloudAdvisorProviderUseConfirmation(
            providerID: providerID,
            confirmedAt: date
        )
        persistConfirmations()
    }

    private func persistConfirmations() {
        let values = confirmations.values.sorted {
            $0.providerID.rawValue < $1.providerID.rawValue
        }
        if let data = try? Self.encoder.encode(values) {
            defaults.set(data, forKey: StorageKey.useConfirmations)
        } else {
            defaults.removeObject(forKey: StorageKey.useConfirmations)
        }
    }

    private static func restoreSelection(
        from defaults: UserDefaults,
        defaultSelection: CloudAdvisorProviderID?
    ) -> CloudAdvisorProviderID? {
        if let raw = defaults.string(forKey: StorageKey.selectedProvider),
           let restored = CloudAdvisorProviderID(rawValue: raw) {
            return restored
        }
        if let defaultSelection {
            defaults.set(defaultSelection.rawValue, forKey: StorageKey.selectedProvider)
        } else {
            defaults.removeObject(forKey: StorageKey.selectedProvider)
        }
        return defaultSelection
    }

    private static func restoreConfirmations(
        from defaults: UserDefaults
    ) -> [CloudAdvisorProviderID: CloudAdvisorProviderUseConfirmation] {
        guard let data = defaults.data(forKey: StorageKey.useConfirmations),
              let restored = try? decoder.decode(
                  [CloudAdvisorProviderUseConfirmation].self,
                  from: data
              ) else {
            return [:]
        }
        return Dictionary(
            restored.lazy
                .filter(\.isCurrent)
                .map { ($0.providerID, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

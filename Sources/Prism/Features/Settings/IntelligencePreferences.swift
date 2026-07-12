import Foundation
import Observation

@MainActor
@Observable
final class IntelligencePreferences {
    enum StorageKey {
        static let enabledOfficialSourceIDs = "intelligence.enabledOfficialSourceIDs"
        static let customSources = "intelligence.customSources"
        static let metadataRetentionDays = "intelligence.metadataRetentionDays"
        static let briefRetentionDays = "intelligence.briefRetentionDays"
    }

    private(set) var enabledOfficialSourceIDs: Set<String>
    var metadataRetentionDays: Int {
        didSet {
            metadataRetentionDays = min(max(metadataRetentionDays, 1), 3_650)
            defaults.set(metadataRetentionDays, forKey: StorageKey.metadataRetentionDays)
        }
    }
    var briefRetentionDays: Int {
        didSet {
            briefRetentionDays = min(max(briefRetentionDays, 1), 3_650)
            defaults.set(briefRetentionDays, forKey: StorageKey.briefRetentionDays)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        let allowedOfficialIDs = Set(OfficialNewsSources.all.filter {
            $0.permittedUse == .commercialDisplay
        }.map(\.sourceID))
        let resolvedOfficialIDs: Set<String>
        if let stored = defaults.array(forKey: StorageKey.enabledOfficialSourceIDs) as? [String],
           Set(stored).isSubset(of: allowedOfficialIDs) {
            resolvedOfficialIDs = Set(stored)
        } else {
            resolvedOfficialIDs = Set(OfficialNewsSources.all.filter(\.isEnabled).map(\.sourceID))
            defaults.set(resolvedOfficialIDs.sorted(), forKey: StorageKey.enabledOfficialSourceIDs)
        }
        defaults.removeObject(forKey: StorageKey.customSources)
        for key in [
            "intelligence.ollamaEnabled",
            "intelligence.ollamaEndpoint",
            "intelligence.ollamaModel"
        ] {
            defaults.removeObject(forKey: key)
        }
        let resolvedMetadataDays = Self.validatedDays(
            defaults.integer(forKey: StorageKey.metadataRetentionDays), fallback: 180
        )
        let resolvedBriefDays = Self.validatedDays(
            defaults.integer(forKey: StorageKey.briefRetentionDays), fallback: 365
        )
        self.defaults = defaults
        enabledOfficialSourceIDs = resolvedOfficialIDs
        metadataRetentionDays = resolvedMetadataDays
        briefRetentionDays = resolvedBriefDays
        defaults.set(resolvedMetadataDays, forKey: StorageKey.metadataRetentionDays)
        defaults.set(resolvedBriefDays, forKey: StorageKey.briefRetentionDays)
    }

    var configuredSources: [NewsSourceDescriptor] {
        OfficialNewsSources.all.map { source in
            Self.copy(
                source,
                enabled: source.permittedUse == .commercialDisplay
                    && enabledOfficialSourceIDs.contains(source.sourceID)
            )
        }
        .sorted { $0.sourceID < $1.sourceID }
    }

    func setOfficialSource(_ sourceID: String, enabled: Bool) {
        guard let source = OfficialNewsSources.all.first(where: { $0.sourceID == sourceID }),
              source.permittedUse == .commercialDisplay else { return }
        if enabled { enabledOfficialSourceIDs.insert(sourceID) }
        else { enabledOfficialSourceIDs.remove(sourceID) }
        defaults.set(enabledOfficialSourceIDs.sorted(), forKey: StorageKey.enabledOfficialSourceIDs)
    }

    private static func copy(
        _ source: NewsSourceDescriptor,
        enabled: Bool
    ) -> NewsSourceDescriptor {
        try! NewsSourceDescriptor(
            sourceID: source.sourceID,
            displayName: source.displayName,
            feedURL: source.feedURL,
            homepageURL: source.homepageURL,
            termsURL: source.termsURL,
            sourceKind: source.sourceKind,
            languages: source.languages,
            licenseID: source.licenseID,
            permittedUse: source.permittedUse,
            attributionText: source.attributionText,
            minimumRefreshSeconds: source.minimumRefreshSeconds,
            maximumEntriesPerResponse: source.maximumEntriesPerResponse,
            isEnabled: enabled
        )
    }

    private static func validatedDays(_ value: Int, fallback: Int) -> Int {
        (1...3_650).contains(value) ? value : fallback
    }
}

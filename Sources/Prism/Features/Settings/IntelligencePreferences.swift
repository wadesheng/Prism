import CoreFoundation
import Foundation
import Observation

@MainActor
@Observable
final class IntelligencePreferences {
    enum StorageKey {
        static let enabledOfficialSourceIDs = "intelligence.enabledOfficialSourceIDs"
        static let customSources = "intelligence.customSources"
        static let ollamaEnabled = "intelligence.ollamaEnabled"
        static let ollamaEndpoint = "intelligence.ollamaEndpoint"
        static let ollamaModel = "intelligence.ollamaModel"
        static let metadataRetentionDays = "intelligence.metadataRetentionDays"
        static let briefRetentionDays = "intelligence.briefRetentionDays"
    }

    private(set) var enabledOfficialSourceIDs: Set<String>
    private(set) var ollamaEnabled: Bool
    private(set) var ollamaEndpoint: String
    private(set) var ollamaModel: String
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

    let noCloudFallbackCopy = "本地模型不可用或输出未通过校验时，Prism 不会切换到云端模型。"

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
        let resolvedEndpoint = defaults.string(forKey: StorageKey.ollamaEndpoint)
            ?? "http://127.0.0.1:11434"
        let resolvedModel = defaults.string(forKey: StorageKey.ollamaModel) ?? "qwen3:8b"
        var resolvedOllamaEnabled = Self.strictBoolean(defaults, key: StorageKey.ollamaEnabled)
        if resolvedOllamaEnabled,
           (try? OllamaConfiguration(
               endpoint: URL(string: resolvedEndpoint) ?? URL(fileURLWithPath: "/"),
               model: resolvedModel
           )) == nil {
            resolvedOllamaEnabled = false
            defaults.set(false, forKey: StorageKey.ollamaEnabled)
        }
        let resolvedMetadataDays = Self.validatedDays(
            defaults.integer(forKey: StorageKey.metadataRetentionDays), fallback: 180
        )
        let resolvedBriefDays = Self.validatedDays(
            defaults.integer(forKey: StorageKey.briefRetentionDays), fallback: 365
        )
        self.defaults = defaults
        enabledOfficialSourceIDs = resolvedOfficialIDs
        ollamaEnabled = resolvedOllamaEnabled
        ollamaEndpoint = resolvedEndpoint
        ollamaModel = resolvedModel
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

    var ollamaConfiguration: OllamaConfiguration? {
        guard ollamaEnabled, let endpoint = URL(string: ollamaEndpoint) else { return nil }
        return try? OllamaConfiguration(endpoint: endpoint, model: ollamaModel)
    }

    func setOfficialSource(_ sourceID: String, enabled: Bool) {
        guard let source = OfficialNewsSources.all.first(where: { $0.sourceID == sourceID }),
              source.permittedUse == .commercialDisplay else { return }
        if enabled { enabledOfficialSourceIDs.insert(sourceID) }
        else { enabledOfficialSourceIDs.remove(sourceID) }
        defaults.set(enabledOfficialSourceIDs.sorted(), forKey: StorageKey.enabledOfficialSourceIDs)
    }

    func saveOllama(enabled: Bool, endpoint: String, model: String) throws {
        let trimmedEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !enabled {
            ollamaEnabled = false
            defaults.set(false, forKey: StorageKey.ollamaEnabled)
            if let url = URL(string: trimmedEndpoint),
               let configuration = try? OllamaConfiguration(endpoint: url, model: trimmedModel) {
                ollamaEndpoint = configuration.endpoint.absoluteString
                ollamaModel = configuration.model
                defaults.set(ollamaEndpoint, forKey: StorageKey.ollamaEndpoint)
                defaults.set(ollamaModel, forKey: StorageKey.ollamaModel)
            }
            return
        }
        let configuration = try OllamaConfiguration(
            endpoint: URL(string: trimmedEndpoint) ?? URL(fileURLWithPath: "/"),
            model: trimmedModel
        )
        ollamaEnabled = enabled
        ollamaEndpoint = configuration.endpoint.absoluteString
        ollamaModel = configuration.model
        defaults.set(enabled, forKey: StorageKey.ollamaEnabled)
        defaults.set(ollamaEndpoint, forKey: StorageKey.ollamaEndpoint)
        defaults.set(ollamaModel, forKey: StorageKey.ollamaModel)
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

    private static func validatedDays(_ value: Int, fallback: Int) -> Int {
        (1...3_650).contains(value) ? value : fallback
    }
}

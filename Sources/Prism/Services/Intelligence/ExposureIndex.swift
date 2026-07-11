import CryptoKit
import Foundation

public enum MacroTopic: String, CaseIterable, Codable, Hashable, Sendable {
    case interestRates
    case inflation
    case financialStability
    case currencyPolicy
}

public enum ExposureIndexError: Error, Equatable, Sendable {
    case invalidAlias
    case tooManyAliases
    case invalidProviderIdentifier
    case tooManyProviderIdentifiers
    case duplicateMetadata(UUID)
    case metadataForInactiveAsset(UUID)
    case tooManyRecords
    case invalidLedgerRevision
    case duplicateRecord(UUID)
    case invalidRecord(UUID)
    case inconsistentDerivedFields
    case digestMismatch
}

public struct ConfirmedExposureMetadata: Codable, Hashable, Sendable {
    public let assetID: UUID
    public let aliases: [String]
    public let providerIdentifiers: [String: String]

    public init(
        assetID: UUID,
        aliases: [String],
        providerIdentifiers: [String: String]
    ) throws {
        guard aliases.count <= 32 else { throw ExposureIndexError.tooManyAliases }
        let normalizedAliases = aliases.map(Self.normalize)
        guard normalizedAliases.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else {
            throw ExposureIndexError.invalidAlias
        }
        guard providerIdentifiers.count <= 32 else {
            throw ExposureIndexError.tooManyProviderIdentifiers
        }
        guard providerIdentifiers.allSatisfy({ key, value in
            IntelligenceValidation.boundedText(key, maximumBytes: 128) != nil
                && IntelligenceValidation.boundedText(value, maximumBytes: 256) != nil
        }) else { throw ExposureIndexError.invalidProviderIdentifier }
        self.assetID = assetID
        self.aliases = Array(Set(normalizedAliases)).sorted()
        self.providerIdentifiers = providerIdentifiers
    }

    private enum CodingKeys: String, CodingKey { case assetID, aliases, providerIdentifiers }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            assetID: values.decode(UUID.self, forKey: .assetID),
            aliases: values.decode([String].self, forKey: .aliases),
            providerIdentifiers: values.decode([String: String].self, forKey: .providerIdentifiers)
        )
    }

    static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }
}

public struct ExposureRecord: Codable, Hashable, Sendable {
    public let assetID: UUID
    public let displayName: String
    public let normalizedAliases: [String]
    public let categoryKey: String
    public let market: Market
    public let currencyCode: String
    public let instrumentIdentifier: InstrumentIdentifier?
    public let providerIdentifiers: [String: String]
}

public struct ExposureIndex: Codable, Hashable, Sendable {
    public static let maximumRecords = 10_000

    public let ledgerRevision: Int
    public let records: [ExposureRecord]
    public let categoryKeys: [String]
    public let currencyCodes: [String]
    public let enabledMacroTopics: [MacroTopic]
    public let digest: String

    public init(
        snapshot: LedgerSnapshot,
        confirmedMetadata: [ConfirmedExposureMetadata],
        enabledMacroTopics: Set<MacroTopic>
    ) throws {
        guard snapshot.portfolio.activeAssets.count <= Self.maximumRecords else {
            throw ExposureIndexError.tooManyRecords
        }
        let activeIDs = Set(snapshot.portfolio.activeAssets.map(\.id))
        var metadataByID: [UUID: ConfirmedExposureMetadata] = [:]
        for metadata in confirmedMetadata {
            guard activeIDs.contains(metadata.assetID) else {
                throw ExposureIndexError.metadataForInactiveAsset(metadata.assetID)
            }
            guard metadataByID.updateValue(metadata, forKey: metadata.assetID) == nil else {
                throw ExposureIndexError.duplicateMetadata(metadata.assetID)
            }
        }
        let records = snapshot.portfolio.activeAssets.map { asset in
            let metadata = metadataByID[asset.id]
            var aliases = Set(metadata?.aliases ?? [])
            aliases.insert(ConfirmedExposureMetadata.normalize(asset.name))
            return ExposureRecord(
                assetID: asset.id,
                displayName: asset.name,
                normalizedAliases: aliases.sorted(),
                categoryKey: asset.category.rawValue,
                market: asset.market,
                currencyCode: asset.currency.isoCode,
                instrumentIdentifier: asset.instrumentIdentifier,
                providerIdentifiers: metadata?.providerIdentifiers ?? [:]
            )
        }.sorted { $0.assetID.uuidString < $1.assetID.uuidString }
        self.ledgerRevision = snapshot.revision
        self.records = records
        categoryKeys = Array(Set(records.map(\.categoryKey))).sorted()
        currencyCodes = Array(Set(records.map(\.currencyCode))).sorted()
        self.enabledMacroTopics = enabledMacroTopics.sorted { $0.rawValue < $1.rawValue }
        digest = Self.makeDigest(
            ledgerRevision: snapshot.revision,
            records: records,
            topics: self.enabledMacroTopics
        )
    }

    private enum CodingKeys: String, CodingKey {
        case ledgerRevision, records, categoryKeys, currencyCodes, enabledMacroTopics, digest
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let ledgerRevision = try values.decode(Int.self, forKey: .ledgerRevision)
        let records = try values.decode([ExposureRecord].self, forKey: .records)
        let categoryKeys = try values.decode([String].self, forKey: .categoryKeys)
        let currencyCodes = try values.decode([String].self, forKey: .currencyCodes)
        let topics = try values.decode([MacroTopic].self, forKey: .enabledMacroTopics)
        let encodedDigest = try values.decode(String.self, forKey: .digest)
        guard ledgerRevision >= 0 else { throw ExposureIndexError.invalidLedgerRevision }
        guard records.count <= Self.maximumRecords else { throw ExposureIndexError.tooManyRecords }
        var recordIDs = Set<UUID>()
        for record in records {
            guard recordIDs.insert(record.assetID).inserted else {
                throw ExposureIndexError.duplicateRecord(record.assetID)
            }
            guard IntelligenceValidation.boundedText(record.displayName, maximumBytes: 512) != nil,
                  !record.normalizedAliases.isEmpty,
                  record.normalizedAliases == Array(Set(record.normalizedAliases)).sorted(),
                  record.normalizedAliases.allSatisfy({
                      $0 == ConfirmedExposureMetadata.normalize($0) && !$0.isEmpty
                          && $0.utf8.count <= 256
                  }),
                  AssetCategory(rawValue: record.categoryKey) != nil,
                  Currency.allCases.contains(where: { $0.isoCode == record.currencyCode }),
                  record.providerIdentifiers.count <= 32,
                  record.providerIdentifiers.allSatisfy({ key, value in
                      IntelligenceValidation.boundedText(key, maximumBytes: 128) != nil
                          && IntelligenceValidation.boundedText(value, maximumBytes: 256) != nil
                  }) else { throw ExposureIndexError.invalidRecord(record.assetID) }
        }
        let canonicalRecords = records.sorted { $0.assetID.uuidString < $1.assetID.uuidString }
        let expectedCategories = Array(Set(records.map(\.categoryKey))).sorted()
        let expectedCurrencies = Array(Set(records.map(\.currencyCode))).sorted()
        let canonicalTopics = Array(Set(topics)).sorted { $0.rawValue < $1.rawValue }
        guard records == canonicalRecords,
              categoryKeys == expectedCategories,
              currencyCodes == expectedCurrencies,
              topics == canonicalTopics else {
            throw ExposureIndexError.inconsistentDerivedFields
        }
        let expectedDigest = Self.makeDigest(
            ledgerRevision: ledgerRevision,
            records: records,
            topics: topics
        )
        guard encodedDigest == expectedDigest else { throw ExposureIndexError.digestMismatch }
        self.ledgerRevision = ledgerRevision
        self.records = records
        self.categoryKeys = categoryKeys
        self.currencyCodes = currencyCodes
        enabledMacroTopics = topics
        digest = expectedDigest
    }

    private static func makeDigest(
        ledgerRevision: Int,
        records: [ExposureRecord],
        topics: [MacroTopic]
    ) -> String {
        var fields = [String(ledgerRevision)]
        for record in records {
            fields += [
                record.assetID.uuidString, record.displayName, record.categoryKey,
                record.market.rawValue, record.currencyCode,
                record.instrumentIdentifier?.canonical ?? "",
                record.normalizedAliases.joined(separator: "\u{1e}")
            ]
            for key in record.providerIdentifiers.keys.sorted() {
                fields.append("\(key)=\(record.providerIdentifiers[key]!)")
            }
        }
        fields.append(contentsOf: topics.map(\.rawValue))
        var data = Data()
        for field in fields {
            let bytes = Data(field.utf8)
            var length = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(bytes)
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

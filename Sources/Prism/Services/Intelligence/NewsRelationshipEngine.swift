import Foundation

public enum NewsClassificationEvidenceError: Error, Equatable, Sendable {
    case invalidNewsItemID
    case invalidEntityName
    case tooManyEntityNames
    case invalidProviderIdentifier
    case tooManyProviderIdentifiers
    case invalidCategoryKey
    case invalidCurrencyCode
    case tooManyClassifications
}

public struct NewsClassificationEvidence: Codable, Hashable, Sendable {
    public let newsItemID: String
    public let entityNames: [String]
    public let providerIdentifiers: [String: String]
    public let categoryKeys: [String]
    public let currencyCodes: [String]
    public let macroTopics: [MacroTopic]

    public init(
        newsItemID: String,
        entityNames: [String],
        providerIdentifiers: [String: String],
        categoryKeys: [String],
        currencyCodes: [String],
        macroTopics: Set<MacroTopic>
    ) throws {
        guard IntelligenceValidation.isSHA256(newsItemID) else {
            throw NewsClassificationEvidenceError.invalidNewsItemID
        }
        guard entityNames.count <= 32 else {
            throw NewsClassificationEvidenceError.tooManyEntityNames
        }
        let names = entityNames.map(ConfirmedExposureMetadata.normalize)
        guard names.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else {
            throw NewsClassificationEvidenceError.invalidEntityName
        }
        guard providerIdentifiers.count <= 32 else {
            throw NewsClassificationEvidenceError.tooManyProviderIdentifiers
        }
        guard providerIdentifiers.allSatisfy({ key, value in
            IntelligenceValidation.boundedText(key, maximumBytes: 128) != nil
                && IntelligenceValidation.boundedText(value, maximumBytes: 256) != nil
        }) else { throw NewsClassificationEvidenceError.invalidProviderIdentifier }
        guard categoryKeys.count <= AssetCategory.allCases.count,
              categoryKeys.allSatisfy({ AssetCategory(rawValue: $0) != nil }) else {
            throw NewsClassificationEvidenceError.invalidCategoryKey
        }
        let supportedCurrencies = Set(Currency.allCases.map(\.isoCode))
        guard currencyCodes.count <= supportedCurrencies.count,
              currencyCodes.allSatisfy(supportedCurrencies.contains) else {
            throw NewsClassificationEvidenceError.invalidCurrencyCode
        }
        self.newsItemID = newsItemID
        self.entityNames = Array(Set(names)).sorted()
        self.providerIdentifiers = providerIdentifiers
        self.categoryKeys = Array(Set(categoryKeys)).sorted()
        self.currencyCodes = Array(Set(currencyCodes)).sorted()
        self.macroTopics = macroTopics.sorted { $0.rawValue < $1.rawValue }
    }

    private enum CodingKeys: String, CodingKey {
        case newsItemID, entityNames, providerIdentifiers, categoryKeys, currencyCodes, macroTopics
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            newsItemID: values.decode(String.self, forKey: .newsItemID),
            entityNames: values.decode([String].self, forKey: .entityNames),
            providerIdentifiers: values.decode([String: String].self, forKey: .providerIdentifiers),
            categoryKeys: values.decode([String].self, forKey: .categoryKeys),
            currencyCodes: values.decode([String].self, forKey: .currencyCodes),
            macroTopics: Set(values.decode([MacroTopic].self, forKey: .macroTopics))
        )
    }
}

public enum NewsRelationshipEngineError: Error, Equatable, Sendable {
    case tooManyItems
    case duplicateItem
    case duplicateClassification
    case classificationForUnknownItem
    case tooManyRelationships
}

public struct NewsRelationshipEngine: Sendable {
    public static let ruleVersion = 1

    public init() {}

    public func relationships(
        for items: [NewsItem],
        classifications: some Sequence<NewsClassificationEvidence>,
        exposures: ExposureIndex
    ) throws -> [NewsRelationship] {
        guard items.count <= NewsSnapshot.maximumItems else {
            throw NewsRelationshipEngineError.tooManyItems
        }
        let itemIDs = Set(items.map(\.id))
        guard itemIDs.count == items.count else { throw NewsRelationshipEngineError.duplicateItem }
        var classificationByID: [String: NewsClassificationEvidence] = [:]
        for classification in classifications {
            guard itemIDs.contains(classification.newsItemID) else {
                throw NewsRelationshipEngineError.classificationForUnknownItem
            }
            guard classificationByID.updateValue(
                classification, forKey: classification.newsItemID
            ) == nil else { throw NewsRelationshipEngineError.duplicateClassification }
        }

        var output: [NewsRelationship] = []
        for item in items.sorted(by: { $0.id < $1.id }) {
            guard let classification = classificationByID[item.id] else { continue }
            output.append(contentsOf: try directRelationships(classification, exposures: exposures))
            for category in classification.categoryKeys where exposures.categoryKeys.contains(category) {
                output.append(try NewsRelationship(
                    newsItemID: item.id,
                    kind: .assetCategory,
                    entityID: "category:\(category)",
                    strength: .moderate,
                    evidence: "official-category:\(category)",
                    ruleID: "category.official-classification",
                    ruleVersion: Self.ruleVersion
                ))
            }
            for currency in classification.currencyCodes where exposures.currencyCodes.contains(currency) {
                output.append(try NewsRelationship(
                    newsItemID: item.id,
                    kind: .currency,
                    entityID: "currency:\(currency)",
                    strength: .moderate,
                    evidence: "official-currency:\(currency)",
                    ruleID: "currency.official-source",
                    ruleVersion: Self.ruleVersion
                ))
            }
            for topic in classification.macroTopics
            where exposures.enabledMacroTopics.contains(topic) && isRelevant(topic, to: exposures) {
                output.append(try NewsRelationship(
                    newsItemID: item.id,
                    kind: .macroTopic,
                    entityID: "macro:\(topic.rawValue)",
                    strength: .contextual,
                    evidence: "official-topic:\(topic.rawValue)",
                    ruleID: "macro.enabled-topic",
                    ruleVersion: Self.ruleVersion
                ))
            }
        }
        guard output.count <= NewsSnapshot.maximumRelationships else {
            throw NewsRelationshipEngineError.tooManyRelationships
        }
        return output.sorted(by: relationshipOrder)
    }

    private func directRelationships(
        _ classification: NewsClassificationEvidence,
        exposures: ExposureIndex
    ) throws -> [NewsRelationship] {
        var byEntity: [String: NewsRelationship] = [:]
        for record in exposures.records {
            let entityID = "asset:\(record.assetID.uuidString.lowercased())"
            var providerEvidence: String?
            for key in classification.providerIdentifiers.keys.sorted() {
                if record.providerIdentifiers[key] == classification.providerIdentifiers[key] {
                    providerEvidence = "\(key):\(classification.providerIdentifiers[key]!)"
                    break
                }
            }
            if let providerEvidence {
                byEntity[entityID] = try NewsRelationship(
                    newsItemID: classification.newsItemID,
                    kind: .directHolding,
                    entityID: entityID,
                    strength: .strong,
                    evidence: providerEvidence,
                    ruleID: "direct.provider-id",
                    ruleVersion: Self.ruleVersion
                )
                continue
            }
            if let alias = classification.entityNames.first(where: {
                record.normalizedAliases.contains($0) && $0.utf8.count >= 2
            }) {
                byEntity[entityID] = try NewsRelationship(
                    newsItemID: classification.newsItemID,
                    kind: .directHolding,
                    entityID: entityID,
                    strength: .strong,
                    evidence: "confirmed-alias:\(alias)",
                    ruleID: "direct.confirmed-alias",
                    ruleVersion: Self.ruleVersion
                )
            }
        }
        return byEntity.values.sorted(by: relationshipOrder)
    }

    private func isRelevant(_ topic: MacroTopic, to exposures: ExposureIndex) -> Bool {
        let categories = Set(exposures.categoryKeys.compactMap(AssetCategory.init(rawValue:)))
        switch topic {
        case .interestRates:
            return !categories.isDisjoint(with: [.deposit, .bond, .wealthManagement])
        case .inflation:
            return !categories.isEmpty
        case .financialStability:
            return !categories.isDisjoint(with: [.deposit, .bond, .fund])
        case .currencyPolicy:
            return !exposures.currencyCodes.isEmpty
        }
    }

    private func relationshipOrder(_ lhs: NewsRelationship, _ rhs: NewsRelationship) -> Bool {
        if lhs.newsItemID != rhs.newsItemID { return lhs.newsItemID < rhs.newsItemID }
        if lhs.kind.rawValue != rhs.kind.rawValue { return lhs.kind.rawValue < rhs.kind.rawValue }
        if lhs.entityID != rhs.entityID { return (lhs.entityID ?? "") < (rhs.entityID ?? "") }
        return lhs.id < rhs.id
    }
}

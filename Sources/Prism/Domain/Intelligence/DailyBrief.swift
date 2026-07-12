import Foundation

public enum BriefNarrativeValidationError: Error, Equatable, Sendable {
    case invalidStatement
    case unknownCitation
    case unknownExposure
    case unknownMetric
    case unsupportedSchemaVersion
    case unsupportedNumericClaim
    case prohibitedInvestmentInstruction
    case invalidConfidence
    case confidenceExceedsMaximum
    case invalidModelID
    case invalidProviderID
    case invalidPromptVersion
    case invalidGeneratedAt
    case tooManyEntries
}

public struct NarrativeStatement: Codable, Hashable, Sendable {
    public let text: String
    public let newsItemIDs: [String]

    public init(text: String, newsItemIDs: [String]) throws {
        guard let text = IntelligenceValidation.boundedText(text, maximumBytes: 4_096),
              !newsItemIDs.isEmpty, newsItemIDs.count <= 20,
              newsItemIDs.allSatisfy(IntelligenceValidation.isSHA256),
              Set(newsItemIDs).count == newsItemIDs.count else {
            throw BriefNarrativeValidationError.invalidStatement
        }
        self.text = text
        self.newsItemIDs = newsItemIDs.sorted()
    }

    private enum CodingKeys: String, CodingKey { case text, newsItemIDs }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            text: values.decode(String.self, forKey: .text),
            newsItemIDs: prismDecodeBoundedArray(
                String.self,
                from: values,
                forKey: .newsItemIDs,
                maximumCount: 20,
                description: "Legacy narrative statement has too many citations."
            )
        )
    }
}

public struct NarrativeInference: Codable, Hashable, Sendable {
    public let text: String
    public let supportingNewsItemIDs: [String]
    public let counterevidenceNewsItemIDs: [String]
    public let exposureIDs: [String]

    public init(
        text: String,
        supportingNewsItemIDs: [String],
        counterevidenceNewsItemIDs: [String],
        exposureIDs: [String]
    ) throws {
        guard let text = IntelligenceValidation.boundedText(text, maximumBytes: 4_096),
              !supportingNewsItemIDs.isEmpty, !exposureIDs.isEmpty,
              supportingNewsItemIDs.count <= 20,
              counterevidenceNewsItemIDs.count <= 20,
              exposureIDs.count <= 1_000,
              supportingNewsItemIDs.allSatisfy(IntelligenceValidation.isSHA256),
              counterevidenceNewsItemIDs.allSatisfy(IntelligenceValidation.isSHA256),
              exposureIDs.allSatisfy({ IntelligenceValidation.boundedText($0, maximumBytes: 256) != nil }) else {
            throw BriefNarrativeValidationError.invalidStatement
        }
        self.text = text
        self.supportingNewsItemIDs = Array(Set(supportingNewsItemIDs)).sorted()
        self.counterevidenceNewsItemIDs = Array(Set(counterevidenceNewsItemIDs)).sorted()
        self.exposureIDs = Array(Set(exposureIDs)).sorted()
    }

    private enum CodingKeys: String, CodingKey {
        case text, supportingNewsItemIDs, counterevidenceNewsItemIDs, exposureIDs
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            text: values.decode(String.self, forKey: .text),
            supportingNewsItemIDs: prismDecodeBoundedArray(
                String.self,
                from: values,
                forKey: .supportingNewsItemIDs,
                maximumCount: 20,
                description: "Legacy narrative inference has too many supporting citations."
            ),
            counterevidenceNewsItemIDs: prismDecodeBoundedArray(
                String.self,
                from: values,
                forKey: .counterevidenceNewsItemIDs,
                maximumCount: 20,
                description: "Legacy narrative inference has too much counterevidence."
            ),
            exposureIDs: prismDecodeBoundedArray(
                String.self,
                from: values,
                forKey: .exposureIDs,
                maximumCount: 1_000,
                description: "Legacy narrative inference has too many exposure references."
            )
        )
    }
}

public struct ValidatedBriefNarrative: Codable, Hashable, Sendable {
    public let sourceReportedFacts: [NarrativeStatement]
    public let sourceOpinions: [NarrativeStatement]
    public let inferences: [NarrativeInference]
    public let advantages: [String]
    public let risks: [String]
    public let dataGaps: [String]
    public let confidence: Decimal
    public let maximumAllowedConfidence: Decimal
    public let modelID: String
    public let providerID: String
    public let promptVersion: Int
    public let generatedAt: Date
    public let boundNewsItemIDs: [String]
    public let boundExposureIDs: [String]

    public init(
        sourceReportedFacts: [NarrativeStatement],
        sourceOpinions: [NarrativeStatement],
        inferences: [NarrativeInference],
        advantages: [String],
        risks: [String],
        dataGaps: [String],
        confidence: Decimal,
        maximumAllowedConfidence: Decimal,
        modelID: String,
        providerID: String,
        promptVersion: Int,
        generatedAt: Date,
        allowedNewsItemIDs: Set<String>,
        allowedExposureIDs: Set<String>
    ) throws {
        let collections = [advantages, risks, dataGaps]
        guard sourceReportedFacts.count <= 20, sourceOpinions.count <= 20,
              inferences.count <= 20, collections.allSatisfy({ $0.count <= 20 }),
              allowedNewsItemIDs.count <= 20,
              allowedExposureIDs.count <= 1_000,
              allowedNewsItemIDs.allSatisfy(IntelligenceValidation.isSHA256),
              allowedExposureIDs.allSatisfy({
                  IntelligenceValidation.boundedText($0, maximumBytes: 256) != nil
              }),
              collections.joined().allSatisfy({ IntelligenceValidation.boundedText($0, maximumBytes: 2_048) != nil }) else {
            throw BriefNarrativeValidationError.tooManyEntries
        }
        let citations = sourceReportedFacts.flatMap(\.newsItemIDs)
            + sourceOpinions.flatMap(\.newsItemIDs)
            + inferences.flatMap(\.supportingNewsItemIDs)
            + inferences.flatMap(\.counterevidenceNewsItemIDs)
        guard citations.allSatisfy(allowedNewsItemIDs.contains) else {
            throw BriefNarrativeValidationError.unknownCitation
        }
        guard inferences.flatMap(\.exposureIDs).allSatisfy(allowedExposureIDs.contains) else {
            throw BriefNarrativeValidationError.unknownExposure
        }
        guard confidence >= 0, confidence <= 1,
              maximumAllowedConfidence >= 0, maximumAllowedConfidence <= 1 else {
            throw BriefNarrativeValidationError.invalidConfidence
        }
        guard confidence <= maximumAllowedConfidence else {
            throw BriefNarrativeValidationError.confidenceExceedsMaximum
        }
        guard let modelID = IntelligenceValidation.boundedText(modelID, maximumBytes: 256) else {
            throw BriefNarrativeValidationError.invalidModelID
        }
        guard let providerID = IntelligenceValidation.boundedText(providerID, maximumBytes: 128) else {
            throw BriefNarrativeValidationError.invalidProviderID
        }
        guard promptVersion > 0 else { throw BriefNarrativeValidationError.invalidPromptVersion }
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw BriefNarrativeValidationError.invalidGeneratedAt
        }
        self.sourceReportedFacts = sourceReportedFacts
        self.sourceOpinions = sourceOpinions
        self.inferences = inferences
        self.advantages = advantages
        self.risks = risks
        self.dataGaps = dataGaps
        self.confidence = confidence
        self.maximumAllowedConfidence = maximumAllowedConfidence
        self.modelID = modelID
        self.providerID = providerID
        self.promptVersion = promptVersion
        self.generatedAt = generatedAt
        boundNewsItemIDs = allowedNewsItemIDs.sorted()
        boundExposureIDs = allowedExposureIDs.sorted()
    }

    private enum CodingKeys: String, CodingKey {
        case sourceReportedFacts, sourceOpinions, inferences, advantages, risks, dataGaps
        case confidence, maximumAllowedConfidence, modelID, providerID, promptVersion
        case generatedAt, boundNewsItemIDs, boundExposureIDs
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let sourceReportedFacts = try prismDecodeBoundedArray(
            NarrativeStatement.self, from: values, forKey: .sourceReportedFacts,
            maximumCount: 20, description: "Legacy narrative has too many reported facts."
        )
        let sourceOpinions = try prismDecodeBoundedArray(
            NarrativeStatement.self, from: values, forKey: .sourceOpinions,
            maximumCount: 20, description: "Legacy narrative has too many source opinions."
        )
        let inferences = try prismDecodeBoundedArray(
            NarrativeInference.self, from: values, forKey: .inferences,
            maximumCount: 20, description: "Legacy narrative has too many inferences."
        )
        let advantages = try prismDecodeBoundedArray(
            String.self, from: values, forKey: .advantages,
            maximumCount: 20, description: "Legacy narrative has too many advantages."
        )
        let risks = try prismDecodeBoundedArray(
            String.self, from: values, forKey: .risks,
            maximumCount: 20, description: "Legacy narrative has too many risks."
        )
        let dataGaps = try prismDecodeBoundedArray(
            String.self, from: values, forKey: .dataGaps,
            maximumCount: 20, description: "Legacy narrative has too many data gaps."
        )
        let boundNewsItemIDs = try prismDecodeBoundedArray(
            String.self, from: values, forKey: .boundNewsItemIDs,
            maximumCount: 20, description: "Legacy narrative has too many bound news IDs."
        )
        let boundExposureIDs = try prismDecodeBoundedArray(
            String.self, from: values, forKey: .boundExposureIDs,
            maximumCount: 1_000, description: "Legacy narrative has too many bound exposure IDs."
        )
        guard boundNewsItemIDs.allSatisfy(IntelligenceValidation.isSHA256),
              Set(boundNewsItemIDs).count == boundNewsItemIDs.count else {
            throw DecodingError.dataCorruptedError(
                forKey: .boundNewsItemIDs,
                in: values,
                debugDescription: "Legacy narrative contains invalid bound news IDs."
            )
        }
        guard boundExposureIDs.allSatisfy({
                  IntelligenceValidation.boundedText($0, maximumBytes: 256) != nil
              }),
              Set(boundExposureIDs).count == boundExposureIDs.count else {
            throw DecodingError.dataCorruptedError(
                forKey: .boundExposureIDs,
                in: values,
                debugDescription: "Legacy narrative contains invalid bound exposure IDs."
            )
        }
        try self.init(
            sourceReportedFacts: sourceReportedFacts,
            sourceOpinions: sourceOpinions,
            inferences: inferences,
            advantages: advantages,
            risks: risks,
            dataGaps: dataGaps,
            confidence: values.decode(Decimal.self, forKey: .confidence),
            maximumAllowedConfidence: values.decode(Decimal.self, forKey: .maximumAllowedConfidence),
            modelID: values.decode(String.self, forKey: .modelID),
            providerID: values.decode(String.self, forKey: .providerID),
            promptVersion: values.decode(Int.self, forKey: .promptVersion),
            generatedAt: values.decode(Date.self, forKey: .generatedAt),
            allowedNewsItemIDs: Set(boundNewsItemIDs),
            allowedExposureIDs: Set(boundExposureIDs)
        )
    }
}

public enum DailyBriefValidationError: Error, Equatable, Sendable {
    case invalidTimeZone
    case invalidRevision
    case invalidLedgerRevision
    case invalidSnapshotRevision
    case invalidInputDigest
    case invalidSelection
    case invalidRelationshipIDs
    case factNotSelected
    case invalidGeneratedAt
    case invalidRuleVersion
    case inconsistentPromptVersion
    case invalidCoverage
}

public struct DailyBriefFact: Codable, Hashable, Sendable {
    public let newsItemID: String
    public let relationshipIDs: [String]
    public let title: String
    public let excerpt: String?
    public let sourceID: String
    public let sourceName: String
    public let originalURL: URL
    public let publishedAt: Date

    public init(
        newsItemID: String, relationshipIDs: [String], title: String, excerpt: String?,
        sourceID: String, sourceName: String, originalURL: URL, publishedAt: Date
    ) throws {
        guard IntelligenceValidation.isSHA256(newsItemID),
              !relationshipIDs.isEmpty, relationshipIDs.count <= 50,
              relationshipIDs.allSatisfy(IntelligenceValidation.isSHA256),
              let title = IntelligenceValidation.boundedText(title, maximumBytes: 512),
              excerpt == nil || IntelligenceValidation.boundedText(excerpt!, maximumBytes: 4_096) != nil,
              let sourceID = IntelligenceValidation.boundedText(sourceID, maximumBytes: 128),
              let sourceName = IntelligenceValidation.boundedText(sourceName, maximumBytes: 256),
              IntelligenceValidation.isHTTPSURL(originalURL, maximumBytes: 2_048),
              BusinessDateValidator.isSupportedUTCInstant(publishedAt) else {
            throw DailyBriefValidationError.invalidSelection
        }
        self.newsItemID = newsItemID
        self.relationshipIDs = Array(Set(relationshipIDs)).sorted()
        self.title = title
        self.excerpt = excerpt
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.originalURL = originalURL
        self.publishedAt = publishedAt
    }
}

public struct BriefSourceCoverage: Codable, Hashable, Sendable {
    public let successfulSourceCount: Int
    public let totalSourceCount: Int
    public let failedSourceIDs: [String]
    public let dataGaps: [String]

    public init(
        successfulSourceCount: Int, totalSourceCount: Int,
        failedSourceIDs: [String], dataGaps: [String]
    ) throws {
        guard totalSourceCount >= 0, successfulSourceCount >= 0,
              successfulSourceCount <= totalSourceCount,
              failedSourceIDs.count <= totalSourceCount,
              failedSourceIDs.allSatisfy({ IntelligenceValidation.boundedText($0, maximumBytes: 128) != nil }),
              dataGaps.count <= 128,
              dataGaps.allSatisfy({ IntelligenceValidation.boundedText($0, maximumBytes: 1_024) != nil }) else {
            throw DailyBriefValidationError.invalidCoverage
        }
        self.successfulSourceCount = successfulSourceCount
        self.totalSourceCount = totalSourceCount
        self.failedSourceIDs = Array(Set(failedSourceIDs)).sorted()
        self.dataGaps = dataGaps
    }
}

public struct DailyBrief: Codable, Hashable, Sendable {
    public let date: FinancialDate
    public let timeZoneID: String
    public let revision: Int
    public let ledgerRevision: Int
    public let newsSnapshotRevision: Int
    public let inputDigest: String
    public let selectedItemIDs: [String]
    public let relationshipIDs: [String]
    public let facts: [DailyBriefFact]
    public let sourceCoverage: BriefSourceCoverage
    /// Read-only compatibility for encrypted brief revisions written by older builds.
    /// Current refresh, presentation, and encoding paths never produce or consume this value.
    public let narrative: ValidatedBriefNarrative?
    public let generatedAt: Date
    public let briefRuleVersion: Int
    /// Read-only compatibility paired with `narrative` for legacy decoding.
    public let aiPromptVersion: Int?

    public init(
        date: FinancialDate, timeZoneID: String, revision: Int, ledgerRevision: Int,
        newsSnapshotRevision: Int, inputDigest: String, selectedItemIDs: [String],
        relationshipIDs: [String], facts: [DailyBriefFact],
        sourceCoverage: BriefSourceCoverage, generatedAt: Date, briefRuleVersion: Int
    ) throws {
        try self.init(
            date: date, timeZoneID: timeZoneID, revision: revision,
            ledgerRevision: ledgerRevision, newsSnapshotRevision: newsSnapshotRevision,
            inputDigest: inputDigest, selectedItemIDs: selectedItemIDs,
            relationshipIDs: relationshipIDs, facts: facts,
            sourceCoverage: sourceCoverage, narrative: nil,
            generatedAt: generatedAt, briefRuleVersion: briefRuleVersion,
            aiPromptVersion: nil
        )
    }

    private init(
        date: FinancialDate, timeZoneID: String, revision: Int, ledgerRevision: Int,
        newsSnapshotRevision: Int, inputDigest: String, selectedItemIDs: [String],
        relationshipIDs: [String], facts: [DailyBriefFact],
        sourceCoverage: BriefSourceCoverage, narrative: ValidatedBriefNarrative?,
        generatedAt: Date, briefRuleVersion: Int, aiPromptVersion: Int?
    ) throws {
        guard TimeZone(identifier: timeZoneID) != nil else { throw DailyBriefValidationError.invalidTimeZone }
        guard revision >= 0 else { throw DailyBriefValidationError.invalidRevision }
        guard ledgerRevision >= 0 else { throw DailyBriefValidationError.invalidLedgerRevision }
        guard newsSnapshotRevision >= 0 else { throw DailyBriefValidationError.invalidSnapshotRevision }
        guard IntelligenceValidation.isSHA256(inputDigest) else { throw DailyBriefValidationError.invalidInputDigest }
        guard selectedItemIDs.count <= 20, Set(selectedItemIDs).count == selectedItemIDs.count,
              selectedItemIDs.allSatisfy(IntelligenceValidation.isSHA256) else {
            throw DailyBriefValidationError.invalidSelection
        }
        guard relationshipIDs.count <= 1_000, Set(relationshipIDs).count == relationshipIDs.count,
              relationshipIDs.allSatisfy(IntelligenceValidation.isSHA256) else {
            throw DailyBriefValidationError.invalidRelationshipIDs
        }
        let selected = Set(selectedItemIDs)
        guard facts.count <= 20, facts.allSatisfy({ selected.contains($0.newsItemID) }) else {
            throw DailyBriefValidationError.factNotSelected
        }
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw DailyBriefValidationError.invalidGeneratedAt
        }
        guard briefRuleVersion > 0 else { throw DailyBriefValidationError.invalidRuleVersion }
        guard (narrative == nil && aiPromptVersion == nil)
                || (narrative != nil && aiPromptVersion == narrative?.promptVersion) else {
            throw DailyBriefValidationError.inconsistentPromptVersion
        }
        self.date = date
        self.timeZoneID = timeZoneID
        self.revision = revision
        self.ledgerRevision = ledgerRevision
        self.newsSnapshotRevision = newsSnapshotRevision
        self.inputDigest = inputDigest
        self.selectedItemIDs = selectedItemIDs
        self.relationshipIDs = relationshipIDs.sorted()
        self.facts = facts
        self.sourceCoverage = sourceCoverage
        self.narrative = narrative
        self.generatedAt = generatedAt
        self.briefRuleVersion = briefRuleVersion
        self.aiPromptVersion = aiPromptVersion
    }

    private enum CodingKeys: String, CodingKey {
        case date, timeZoneID, revision, ledgerRevision, newsSnapshotRevision, inputDigest
        case selectedItemIDs, relationshipIDs, facts, sourceCoverage, narrative
        case generatedAt, briefRuleVersion, aiPromptVersion
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            date: values.decode(FinancialDate.self, forKey: .date),
            timeZoneID: values.decode(String.self, forKey: .timeZoneID),
            revision: values.decode(Int.self, forKey: .revision),
            ledgerRevision: values.decode(Int.self, forKey: .ledgerRevision),
            newsSnapshotRevision: values.decode(Int.self, forKey: .newsSnapshotRevision),
            inputDigest: values.decode(String.self, forKey: .inputDigest),
            selectedItemIDs: values.decode([String].self, forKey: .selectedItemIDs),
            relationshipIDs: values.decode([String].self, forKey: .relationshipIDs),
            facts: values.decode([DailyBriefFact].self, forKey: .facts),
            sourceCoverage: values.decode(BriefSourceCoverage.self, forKey: .sourceCoverage),
            narrative: values.decodeIfPresent(ValidatedBriefNarrative.self, forKey: .narrative),
            generatedAt: values.decode(Date.self, forKey: .generatedAt),
            briefRuleVersion: values.decode(Int.self, forKey: .briefRuleVersion),
            aiPromptVersion: values.decodeIfPresent(Int.self, forKey: .aiPromptVersion)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(date, forKey: .date)
        try values.encode(timeZoneID, forKey: .timeZoneID)
        try values.encode(revision, forKey: .revision)
        try values.encode(ledgerRevision, forKey: .ledgerRevision)
        try values.encode(newsSnapshotRevision, forKey: .newsSnapshotRevision)
        try values.encode(inputDigest, forKey: .inputDigest)
        try values.encode(selectedItemIDs, forKey: .selectedItemIDs)
        try values.encode(relationshipIDs, forKey: .relationshipIDs)
        try values.encode(facts, forKey: .facts)
        try values.encode(sourceCoverage, forKey: .sourceCoverage)
        try values.encode(generatedAt, forKey: .generatedAt)
        try values.encode(briefRuleVersion, forKey: .briefRuleVersion)
    }
}

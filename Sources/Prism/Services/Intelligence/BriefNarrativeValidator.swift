import Foundation

public struct BriefAnalysisNewsItem: Encodable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let excerpt: String?
    public let sourceName: String
    public let publishedAt: Date

    public init(
        id: String, title: String, excerpt: String?, sourceName: String, publishedAt: Date
    ) throws {
        guard IntelligenceValidation.isSHA256(id),
              let title = IntelligenceValidation.boundedText(title, maximumBytes: 512),
              excerpt == nil || IntelligenceValidation.boundedText(excerpt!, maximumBytes: 4_096) != nil,
              let sourceName = IntelligenceValidation.boundedText(sourceName, maximumBytes: 256),
              BusinessDateValidator.isSupportedUTCInstant(publishedAt) else {
            throw BriefNarrativeValidationError.invalidStatement
        }
        self.id = id
        self.title = title
        self.excerpt = excerpt?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceName = sourceName
        self.publishedAt = publishedAt
    }
}

public struct BriefAnalysisExposure: Encodable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let kind: String

    public init(id: String, displayName: String, kind: String) throws {
        guard let id = IntelligenceValidation.boundedText(id, maximumBytes: 256),
              let displayName = IntelligenceValidation.boundedText(displayName, maximumBytes: 512),
              let kind = IntelligenceValidation.boundedText(kind, maximumBytes: 64) else {
            throw BriefNarrativeValidationError.invalidStatement
        }
        self.id = id
        self.displayName = displayName
        self.kind = kind
    }
}

public struct BriefAnalysisMetric: Encodable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let value: String

    public init(id: String, displayName: String, value: String) throws {
        guard let id = IntelligenceValidation.boundedText(id, maximumBytes: 128),
              let displayName = IntelligenceValidation.boundedText(displayName, maximumBytes: 256),
              let value = IntelligenceValidation.boundedText(value, maximumBytes: 128) else {
            throw BriefNarrativeValidationError.invalidStatement
        }
        self.id = id
        self.displayName = displayName
        self.value = value
    }
}

public struct BriefAnalysisInput: Encodable, Hashable, Sendable {
    public static let schemaVersion = 1
    public static let maximumNewsItems = 20

    public let schemaVersion: Int
    public let newsItems: [BriefAnalysisNewsItem]
    public let exposures: [BriefAnalysisExposure]
    public let metrics: [BriefAnalysisMetric]
    public let maximumAllowedConfidence: Decimal
    public let generatedAt: Date

    public init(
        newsItems: [BriefAnalysisNewsItem],
        exposures: [BriefAnalysisExposure],
        metrics: [BriefAnalysisMetric],
        maximumAllowedConfidence: Decimal,
        generatedAt: Date
    ) throws {
        guard newsItems.count <= Self.maximumNewsItems,
              exposures.count <= 200, metrics.count <= 100,
              Set(newsItems.map(\.id)).count == newsItems.count,
              Set(exposures.map(\.id)).count == exposures.count,
              Set(metrics.map(\.id)).count == metrics.count,
              maximumAllowedConfidence >= 0, maximumAllowedConfidence <= 1,
              BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw BriefNarrativeValidationError.tooManyEntries
        }
        schemaVersion = Self.schemaVersion
        self.newsItems = newsItems.sorted { $0.id < $1.id }
        self.exposures = exposures.sorted { $0.id < $1.id }
        self.metrics = metrics.sorted { $0.id < $1.id }
        self.maximumAllowedConfidence = maximumAllowedConfidence
        self.generatedAt = generatedAt
    }
}

public struct OllamaNarrativeStatement: Codable, Hashable, Sendable {
    public let text: String
    public let newsItemIDs: [String]
    public let metricIDs: [String]

    public init(text: String, newsItemIDs: [String], metricIDs: [String]) throws {
        guard let text = IntelligenceValidation.boundedText(text, maximumBytes: 4_096),
              !newsItemIDs.isEmpty, newsItemIDs.count <= 20, metricIDs.count <= 20,
              Set(newsItemIDs).count == newsItemIDs.count,
              Set(metricIDs).count == metricIDs.count,
              newsItemIDs.allSatisfy(IntelligenceValidation.isSHA256),
              metricIDs.allSatisfy({ IntelligenceValidation.boundedText($0, maximumBytes: 128) != nil }) else {
            throw BriefNarrativeValidationError.invalidStatement
        }
        self.text = text
        self.newsItemIDs = newsItemIDs.sorted()
        self.metricIDs = metricIDs.sorted()
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            text: values.decode(String.self, forKey: .text),
            newsItemIDs: values.decode([String].self, forKey: .newsItemIDs),
            metricIDs: values.decode([String].self, forKey: .metricIDs)
        )
    }

    private enum CodingKeys: String, CodingKey { case text, newsItemIDs, metricIDs }
}

public struct OllamaNarrativeInference: Codable, Hashable, Sendable {
    public let text: String
    public let supportingNewsItemIDs: [String]
    public let counterevidenceNewsItemIDs: [String]
    public let exposureIDs: [String]
    public let metricIDs: [String]

    public init(
        text: String, supportingNewsItemIDs: [String], counterevidenceNewsItemIDs: [String],
        exposureIDs: [String], metricIDs: [String]
    ) throws {
        guard let text = IntelligenceValidation.boundedText(text, maximumBytes: 4_096),
              !supportingNewsItemIDs.isEmpty, !exposureIDs.isEmpty,
              supportingNewsItemIDs.count <= 20, counterevidenceNewsItemIDs.count <= 20,
              exposureIDs.count <= 20, metricIDs.count <= 20,
              supportingNewsItemIDs.allSatisfy(IntelligenceValidation.isSHA256),
              counterevidenceNewsItemIDs.allSatisfy(IntelligenceValidation.isSHA256),
              exposureIDs.allSatisfy({ IntelligenceValidation.boundedText($0, maximumBytes: 256) != nil }),
              metricIDs.allSatisfy({ IntelligenceValidation.boundedText($0, maximumBytes: 128) != nil }) else {
            throw BriefNarrativeValidationError.invalidStatement
        }
        self.text = text
        self.supportingNewsItemIDs = Array(Set(supportingNewsItemIDs)).sorted()
        self.counterevidenceNewsItemIDs = Array(Set(counterevidenceNewsItemIDs)).sorted()
        self.exposureIDs = Array(Set(exposureIDs)).sorted()
        self.metricIDs = Array(Set(metricIDs)).sorted()
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            text: values.decode(String.self, forKey: .text),
            supportingNewsItemIDs: values.decode([String].self, forKey: .supportingNewsItemIDs),
            counterevidenceNewsItemIDs: values.decode([String].self, forKey: .counterevidenceNewsItemIDs),
            exposureIDs: values.decode([String].self, forKey: .exposureIDs),
            metricIDs: values.decode([String].self, forKey: .metricIDs)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case text, supportingNewsItemIDs, counterevidenceNewsItemIDs, exposureIDs, metricIDs
    }
}

public struct OllamaNarrativeOutput: Hashable, Sendable {
    public let schemaVersion: Int
    public let sourceReportedFacts: [OllamaNarrativeStatement]
    public let sourceOpinions: [OllamaNarrativeStatement]
    public let inferences: [OllamaNarrativeInference]
    public let advantages: [String]
    public let risks: [String]
    public let dataGaps: [String]
    public let confidence: Decimal
    public let modelID: String
    public let promptVersion: Int
    public let generatedAt: Date

    public init(
        schemaVersion: Int,
        sourceReportedFacts: [OllamaNarrativeStatement],
        sourceOpinions: [OllamaNarrativeStatement],
        inferences: [OllamaNarrativeInference],
        advantages: [String], risks: [String], dataGaps: [String],
        confidence: Decimal, modelID: String, promptVersion: Int, generatedAt: Date
    ) throws {
        let textCollections = [advantages, risks, dataGaps]
        guard sourceReportedFacts.count <= 20, sourceOpinions.count <= 20,
              inferences.count <= 20, textCollections.allSatisfy({ $0.count <= 20 }),
              textCollections.joined().allSatisfy({
                  IntelligenceValidation.boundedText($0, maximumBytes: 2_048) != nil
              }), confidence >= 0, confidence <= 1,
              IntelligenceValidation.boundedText(modelID, maximumBytes: 256) != nil,
              promptVersion > 0, BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw BriefNarrativeValidationError.invalidStatement
        }
        self.schemaVersion = schemaVersion
        self.sourceReportedFacts = sourceReportedFacts
        self.sourceOpinions = sourceOpinions
        self.inferences = inferences
        self.advantages = advantages
        self.risks = risks
        self.dataGaps = dataGaps
        self.confidence = confidence
        self.modelID = modelID
        self.promptVersion = promptVersion
        self.generatedAt = generatedAt
    }
}

public struct BriefNarrativeValidator: Sendable {
    public init() {}

    public func validate(
        _ output: OllamaNarrativeOutput,
        against input: BriefAnalysisInput
    ) throws -> ValidatedBriefNarrative {
        guard output.schemaVersion == BriefAnalysisInput.schemaVersion else {
            throw BriefNarrativeValidationError.unsupportedSchemaVersion
        }
        let itemIDs = Set(input.newsItems.map(\.id))
        let exposureIDs = Set(input.exposures.map(\.id))
        let metricIDs = Set(input.metrics.map(\.id))
        let citedItemIDs = output.sourceReportedFacts.flatMap(\.newsItemIDs)
            + output.sourceOpinions.flatMap(\.newsItemIDs)
            + output.inferences.flatMap(\.supportingNewsItemIDs)
            + output.inferences.flatMap(\.counterevidenceNewsItemIDs)
        guard citedItemIDs.allSatisfy(itemIDs.contains) else {
            throw BriefNarrativeValidationError.unknownCitation
        }
        guard output.inferences.flatMap(\.exposureIDs).allSatisfy(exposureIDs.contains) else {
            throw BriefNarrativeValidationError.unknownExposure
        }
        let citedMetricIDs = output.sourceReportedFacts.flatMap(\.metricIDs)
            + output.sourceOpinions.flatMap(\.metricIDs)
            + output.inferences.flatMap(\.metricIDs)
        guard citedMetricIDs.allSatisfy(metricIDs.contains) else {
            throw BriefNarrativeValidationError.unknownMetric
        }

        let allText = output.sourceReportedFacts.map(\.text)
            + output.sourceOpinions.map(\.text)
            + output.inferences.map(\.text)
            + output.advantages + output.risks + output.dataGaps
        guard !allText.contains(where: Self.containsProhibitedInstruction) else {
            throw BriefNarrativeValidationError.prohibitedInvestmentInstruction
        }
        for statement in output.sourceReportedFacts {
            try validateNumbers(statement.text, itemIDs: statement.newsItemIDs,
                                metricIDs: statement.metricIDs, input: input)
        }
        for statement in output.sourceOpinions {
            try validateNumbers(statement.text, itemIDs: statement.newsItemIDs,
                                metricIDs: statement.metricIDs, input: input)
        }
        for inference in output.inferences {
            try validateNumbers(
                inference.text,
                itemIDs: inference.supportingNewsItemIDs + inference.counterevidenceNewsItemIDs,
                metricIDs: inference.metricIDs,
                input: input
            )
        }
        for uncitedText in output.advantages + output.risks + output.dataGaps {
            try validateNumbers(uncitedText, itemIDs: [], metricIDs: [], input: input)
        }

        return try ValidatedBriefNarrative(
            sourceReportedFacts: output.sourceReportedFacts.map {
                try NarrativeStatement(text: $0.text, newsItemIDs: $0.newsItemIDs)
            },
            sourceOpinions: output.sourceOpinions.map {
                try NarrativeStatement(text: $0.text, newsItemIDs: $0.newsItemIDs)
            },
            inferences: output.inferences.map {
                try NarrativeInference(
                    text: $0.text,
                    supportingNewsItemIDs: $0.supportingNewsItemIDs,
                    counterevidenceNewsItemIDs: $0.counterevidenceNewsItemIDs,
                    exposureIDs: $0.exposureIDs
                )
            },
            advantages: output.advantages, risks: output.risks, dataGaps: output.dataGaps,
            confidence: output.confidence,
            maximumAllowedConfidence: input.maximumAllowedConfidence,
            modelID: output.modelID, providerID: "ollama.local",
            promptVersion: output.promptVersion, generatedAt: output.generatedAt,
            allowedNewsItemIDs: itemIDs, allowedExposureIDs: exposureIDs
        )
    }

    private func validateNumbers(
        _ text: String, itemIDs: [String], metricIDs: [String], input: BriefAnalysisInput
    ) throws {
        let tokens = Self.numericTokens(in: text)
        guard !tokens.isEmpty else { return }
        let citedItems = input.newsItems.filter { itemIDs.contains($0.id) }
        let citedMetrics = input.metrics.filter { metricIDs.contains($0.id) }
        let evidence = citedItems.flatMap { [$0.title, $0.excerpt ?? ""] }
            + citedMetrics.map(\.value)
        let normalizedEvidence = evidence.map(Self.normalizeNumberText)
        guard tokens.allSatisfy({ token in
            let normalized = Self.normalizeNumberText(token)
            return normalizedEvidence.contains(where: { $0.contains(normalized) })
        }) else {
            throw BriefNarrativeValidationError.unsupportedNumericClaim
        }
    }

    private static func numericTokens(in text: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: #"[+-]?\d[\d,]*(?:\.\d+)?(?:[%％])?"#)
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: range).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    private static func normalizeNumberText(_ value: String) -> String {
        value.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "％", with: "%")
            .lowercased()
    }

    private static func containsProhibitedInstruction(_ text: String) -> Bool {
        let normalized = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        let phrases = [
            "buy ", "sell ", "purchase ", "shares", "increase position", "reduce position",
            "position size", "target price", "price target", "guaranteed return", "guarantee a ",
            "should buy", "should sell", "recommend buying", "recommend selling",
            "take profit", "stop loss", "overweight", "underweight",
            "建议买入", "建议卖出", "应买入", "应卖出", "买入", "卖出", "加仓", "减仓",
            "仓位", "目标价", "保证收益", "稳赚", "止盈", "止损"
        ]
        return phrases.contains(where: normalized.contains)
    }
}

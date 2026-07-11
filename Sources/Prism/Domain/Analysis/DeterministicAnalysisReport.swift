import Foundation

public enum AnalysisEvidenceUnavailableReason: String, Codable, Equatable, Sendable {
    case notProvided
}

public enum AnalysisReportDataGapReason: String, Codable, Equatable, Sendable {
    case notProvided
    case calculationUnavailable
    case containsDataGaps
}

public enum AnalysisEvidenceSection<Value>: Codable, Equatable, Sendable
where Value: Codable & Equatable & Sendable {
    case available(Value)
    case unavailable(reason: AnalysisEvidenceUnavailableReason)

    private enum Kind: String, Codable { case available, unavailable }
    private enum CodingKeys: String, CodingKey { case kind, value, reason }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(try container.decode(Value.self, forKey: .value))
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    AnalysisEvidenceUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(value):
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(value, forKey: .value)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public enum AnalysisReportSectionID: String, CaseIterable, Codable, Hashable, Sendable {
    case financialHealth
    case profitLoss
    case concentration
    case goals
    case rebalancing
    case timeWeightedReturn
    case moneyWeightedReturn
    case volatility
    case drawdown
    case riskContribution
    case stressTest
}

public struct AnalysisReportDataGap: Codable, Equatable, Sendable {
    public let section: AnalysisReportSectionID
    public let reason: AnalysisReportDataGapReason

    public init(section: AnalysisReportSectionID, reason: AnalysisReportDataGapReason) {
        self.section = section
        self.reason = reason
    }
}

public enum AnalysisReportStatus: String, Codable, Equatable, Sendable {
    case complete
    case partial
    case degraded
}

public struct DeterministicAnalysisReport: Codable, Equatable, Sendable {
    public static let formulaVersion = "deterministic-analysis-report-v1"

    public let snapshot: AnalysisSnapshot
    public let portfolioAnalysis: PortfolioAnalysisResult
    public let timeWeightedReturn: AnalysisEvidenceSection<TimeWeightedReturnResult>
    public let moneyWeightedReturn: AnalysisEvidenceSection<MoneyWeightedReturnResult>
    public let volatility: AnalysisEvidenceSection<AnnualizedVolatilityResult>
    public let drawdown: AnalysisEvidenceSection<MaximumDrawdownResult>
    public let riskContribution: AnalysisEvidenceSection<RiskContributionResult>
    public let stressTest: AnalysisEvidenceSection<StressTestResult>
    public let dataGaps: [AnalysisReportDataGap]
    public let status: AnalysisReportStatus
    public let formulaVersion: String

    init(snapshot: AnalysisSnapshot) {
        self.snapshot = snapshot
        portfolioAnalysis = PortfolioAnalysisEngine().analyze(snapshot.portfolioInput)
        let evidence = snapshot.evidence
        let timeWeightedResult = evidence.timeWeightedPeriods.map {
            ReturnEngine().timeWeightedReturn(for: $0)
        }
        let moneyWeightedResult = evidence.moneyWeightedCashFlows.map {
            ReturnEngine().moneyWeightedReturn(for: $0)
        }
        let volatilityResult = evidence.volatility.map {
            RiskEngine().annualizedVolatility(
                for: $0.observations,
                frequency: $0.frequency,
                scope: $0.scope
            )
        }
        let drawdownResult = evidence.drawdown.map {
            RiskEngine().maximumDrawdown(for: $0.observations, scope: $0.scope)
        }
        let riskContributionResult = evidence.riskContribution.map {
            RiskContributionEngine().analyze($0)
        }
        let stressTestResult = evidence.stressTest.map {
            StressTestEngine().analyze($0)
        }
        timeWeightedReturn = timeWeightedResult.map(AnalysisEvidenceSection.available)
            ?? .unavailable(reason: .notProvided)
        moneyWeightedReturn = moneyWeightedResult.map(AnalysisEvidenceSection.available)
            ?? .unavailable(reason: .notProvided)
        volatility = volatilityResult.map(AnalysisEvidenceSection.available)
            ?? .unavailable(reason: .notProvided)
        drawdown = drawdownResult.map(AnalysisEvidenceSection.available)
            ?? .unavailable(reason: .notProvided)
        riskContribution = riskContributionResult.map(AnalysisEvidenceSection.available)
            ?? .unavailable(reason: .notProvided)
        stressTest = stressTestResult.map(AnalysisEvidenceSection.available)
            ?? .unavailable(reason: .notProvided)

        var gapReasons: [AnalysisReportSectionID: AnalysisReportDataGapReason] = [:]
        Self.appendPortfolioGapReasons(portfolioAnalysis, to: &gapReasons)
        gapReasons[.timeWeightedReturn] = analysisGapReason(
            provided: timeWeightedResult,
            isUsable: timeWeightedResult.map { analysisIsAvailable($0.combinedReturn) }
        )
        gapReasons[.moneyWeightedReturn] = analysisGapReason(
            provided: moneyWeightedResult,
            isUsable: moneyWeightedResult.map { analysisIsAvailable($0.rate) }
        )
        gapReasons[.volatility] = analysisGapReason(
            provided: volatilityResult,
            isUsable: volatilityResult.map { analysisIsAvailable($0.annualizedVolatility) }
        )
        gapReasons[.drawdown] = analysisGapReason(
            provided: drawdownResult,
            isUsable: drawdownResult.map { analysisIsAvailable($0.maximumDrawdown) }
        )
        gapReasons[.riskContribution] = analysisGapReason(
            provided: riskContributionResult,
            isUsable: riskContributionResult.map { analysisIsAvailable($0.outcome) }
        )
        gapReasons[.stressTest] = analysisGapReason(
            provided: stressTestResult,
            isUsable: stressTestResult.map { $0.dataGaps.isEmpty },
            unusableReason: .containsDataGaps
        )
        let gaps = AnalysisReportSectionID.allCases.compactMap { section in
            gapReasons[section].map {
                AnalysisReportDataGap(section: section, reason: $0)
            }
        }
        dataGaps = gaps
        if snapshot.qualityIssues.contains(where: { $0.severity == .critical }) {
            status = .degraded
        } else if gaps.isEmpty {
            status = .complete
        } else {
            status = .partial
        }
        formulaVersion = Self.formulaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case snapshot
        case portfolioAnalysis
        case timeWeightedReturn
        case moneyWeightedReturn
        case volatility
        case drawdown
        case riskContribution
        case stressTest
        case dataGaps
        case status
        case formulaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let encoded = Self(
            snapshot: try container.decode(AnalysisSnapshot.self, forKey: .snapshot),
            portfolioAnalysis: try container.decode(
                PortfolioAnalysisResult.self,
                forKey: .portfolioAnalysis
            ),
            timeWeightedReturn: try container.decode(
                AnalysisEvidenceSection<TimeWeightedReturnResult>.self,
                forKey: .timeWeightedReturn
            ),
            moneyWeightedReturn: try container.decode(
                AnalysisEvidenceSection<MoneyWeightedReturnResult>.self,
                forKey: .moneyWeightedReturn
            ),
            volatility: try container.decode(
                AnalysisEvidenceSection<AnnualizedVolatilityResult>.self,
                forKey: .volatility
            ),
            drawdown: try container.decode(
                AnalysisEvidenceSection<MaximumDrawdownResult>.self,
                forKey: .drawdown
            ),
            riskContribution: try container.decode(
                AnalysisEvidenceSection<RiskContributionResult>.self,
                forKey: .riskContribution
            ),
            stressTest: try container.decode(
                AnalysisEvidenceSection<StressTestResult>.self,
                forKey: .stressTest
            ),
            dataGaps: try analysisReportDecodeBoundedArray(
                AnalysisReportDataGap.self,
                from: container,
                forKey: .dataGaps,
                maximumCount: AnalysisReportSectionID.allCases.count
            ),
            status: try container.decode(AnalysisReportStatus.self, forKey: .status),
            formulaVersion: try container.decode(String.self, forKey: .formulaVersion)
        )
        let derived = Self(snapshot: encoded.snapshot)
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .formulaVersion,
                in: container,
                debugDescription: "Report does not match its versioned snapshot."
            )
        }
        self = derived
    }

    private init(
        snapshot: AnalysisSnapshot,
        portfolioAnalysis: PortfolioAnalysisResult,
        timeWeightedReturn: AnalysisEvidenceSection<TimeWeightedReturnResult>,
        moneyWeightedReturn: AnalysisEvidenceSection<MoneyWeightedReturnResult>,
        volatility: AnalysisEvidenceSection<AnnualizedVolatilityResult>,
        drawdown: AnalysisEvidenceSection<MaximumDrawdownResult>,
        riskContribution: AnalysisEvidenceSection<RiskContributionResult>,
        stressTest: AnalysisEvidenceSection<StressTestResult>,
        dataGaps: [AnalysisReportDataGap],
        status: AnalysisReportStatus,
        formulaVersion: String
    ) {
        self.snapshot = snapshot
        self.portfolioAnalysis = portfolioAnalysis
        self.timeWeightedReturn = timeWeightedReturn
        self.moneyWeightedReturn = moneyWeightedReturn
        self.volatility = volatility
        self.drawdown = drawdown
        self.riskContribution = riskContribution
        self.stressTest = stressTest
        self.dataGaps = dataGaps
        self.status = status
        self.formulaVersion = formulaVersion
    }

    public func encode(to encoder: Encoder) throws {
        guard self == Self(snapshot: snapshot) else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "Report does not match its versioned snapshot."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(snapshot, forKey: .snapshot)
        try container.encode(portfolioAnalysis, forKey: .portfolioAnalysis)
        try container.encode(timeWeightedReturn, forKey: .timeWeightedReturn)
        try container.encode(moneyWeightedReturn, forKey: .moneyWeightedReturn)
        try container.encode(volatility, forKey: .volatility)
        try container.encode(drawdown, forKey: .drawdown)
        try container.encode(riskContribution, forKey: .riskContribution)
        try container.encode(stressTest, forKey: .stressTest)
        try container.encode(dataGaps, forKey: .dataGaps)
        try container.encode(status, forKey: .status)
        try container.encode(formulaVersion, forKey: .formulaVersion)
    }

    public func canonicalJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(self)
    }

    private static func appendPortfolioGapReasons(
        _ analysis: PortfolioAnalysisResult,
        to reasons: inout [
            AnalysisReportSectionID: AnalysisReportDataGapReason
        ]
    ) {
        if let health = analysis.financialHealth.analysisValue {
            if health.metrics.contains(where: { !analysisIsAvailable($0.value) }) {
                reasons[.financialHealth] = .containsDataGaps
            }
        } else {
            reasons[.financialHealth] = .calculationUnavailable
        }
        if let results = analysis.profitLoss.analysisValue {
            if results.contains(where: { !analysisIsAvailable($0.totalProfitLoss) }) {
                reasons[.profitLoss] = .containsDataGaps
            }
        } else {
            reasons[.profitLoss] = .calculationUnavailable
        }
        if let concentration = analysis.concentration.analysisValue {
            if !analysisIsAvailable(concentration.largestItemShare)
                || !analysisIsAvailable(concentration.hhi) {
                reasons[.concentration] = .containsDataGaps
            }
        } else {
            reasons[.concentration] = .calculationUnavailable
        }
        if let goals = analysis.goals.analysisValue {
            if goals.contains(where: { !analysisIsAvailable($0.outcome) }) {
                reasons[.goals] = .containsDataGaps
            }
        } else {
            reasons[.goals] = .calculationUnavailable
        }
        if let rebalancing = analysis.rebalancing.analysisValue {
            if !analysisIsAvailable(rebalancing.outcome) {
                reasons[.rebalancing] = .containsDataGaps
            }
        } else {
            reasons[.rebalancing] = .calculationUnavailable
        }
    }
}

private extension PortfolioAnalysisSection {
    var analysisValue: Value? {
        guard case let .available(value) = self else { return nil }
        return value
    }
}

private func analysisGapReason<Value>(
    provided: Value?,
    isUsable: Bool?,
    unusableReason: AnalysisReportDataGapReason = .calculationUnavailable
) -> AnalysisReportDataGapReason? {
    guard provided != nil else { return .notProvided }
    return isUsable == true ? nil : unusableReason
}

private func analysisIsAvailable(_ value: MetricValue) -> Bool {
    guard case .available = value else { return false }
    return true
}

private func analysisIsAvailable(_ value: ProfitLossMoneyValue) -> Bool {
    guard case .available = value else { return false }
    return true
}

private func analysisIsAvailable(_ value: ReturnValue) -> Bool {
    guard case .available = value else { return false }
    return true
}

private func analysisIsAvailable(_ value: RiskValue) -> Bool {
    guard case .available = value else { return false }
    return true
}

private func analysisIsAvailable(_ value: RiskContributionOutcome) -> Bool {
    guard case .available = value else { return false }
    return true
}

private func analysisIsAvailable(_ value: GoalProjectionOutcome) -> Bool {
    guard case .available = value else { return false }
    return true
}

private func analysisIsAvailable(_ value: RebalancingOutcome) -> Bool {
    guard case .available = value else { return false }
    return true
}

private func analysisReportDecodeBoundedArray<Element: Decodable, Key: CodingKey>(
    _ type: Element.Type,
    from container: KeyedDecodingContainer<Key>,
    forKey key: Key,
    maximumCount: Int
) throws -> [Element] {
    let nestedDecoder = try container.superDecoder(forKey: key)
    var nested = try nestedDecoder.unkeyedContainer()
    if let count = nested.count, count > maximumCount {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: "The analysis-report collection exceeds its limit."
        )
    }
    var values: [Element] = []
    values.reserveCapacity(min(nested.count ?? 0, maximumCount))
    while !nested.isAtEnd, values.count <= maximumCount {
        values.append(try nested.decode(type))
    }
    guard nested.isAtEnd, values.count <= maximumCount else {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: "The analysis-report collection exceeds its limit."
        )
    }
    return values
}

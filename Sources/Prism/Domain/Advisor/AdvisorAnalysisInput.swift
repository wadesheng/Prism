import CryptoKit
import Foundation

public enum AdvisorInputError: Error, Equatable, Sendable {
    case invalidField(String)
    case invalidCollection(String)
    case unsupportedSchemaVersion(Int)
    case nonCanonicalCollection(String)
    case derivedFieldMismatch(String)
}

public enum AdvisorMetricUnit: String, Codable, Sendable {
    case money
    case ratio
    case months
    case count
    case days
    case text
}

public struct AdvisorMetric: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let value: String
    public let unit: AdvisorMetricUnit

    public init(id: String, value: String, unit: AdvisorMetricUnit) throws {
        self.id = try AdvisorInputValidation.stableID(id, field: "metric.id")
        self.value = try AdvisorInputValidation.boundedValue(value, field: "metric.value")
        self.unit = unit
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, value, unit }

    public init(from decoder: Decoder) throws {
        try AdvisorInputValidation.requireKnownKeys(
            decoder,
            allowed: CodingKeys.allCases.map(\.rawValue),
            requireAll: true,
            field: "metric"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try container.decode(String.self, forKey: .id)
        let rawValue = try container.decode(String.self, forKey: .value)
        try self.init(
            id: rawID,
            value: rawValue,
            unit: container.decode(AdvisorMetricUnit.self, forKey: .unit)
        )
        try AdvisorInputValidation.requireCanonical(rawID, equals: id, field: "metric.id")
        try AdvisorInputValidation.requireCanonical(rawValue, equals: value, field: "metric.value")
    }
}

public struct AdvisorAllocationFact: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let category: AssetCategory
    public let currentWeight: String
    public let minimumWeight: String?
    public let targetWeight: String?
    public let maximumWeight: String?
    public let status: String
    public let adjustmentToBoundary: String?
    public let adjustmentToTarget: String?

    public init(
        category: AssetCategory,
        currentWeight: String,
        minimumWeight: String?,
        targetWeight: String?,
        maximumWeight: String?,
        status: String,
        adjustmentToBoundary: String?,
        adjustmentToTarget: String?
    ) throws {
        self.id = "allocation:\(category.rawValue)"
        self.category = category
        self.currentWeight = try AdvisorInputValidation.boundedValue(
            currentWeight,
            field: "allocation.currentWeight"
        )
        self.minimumWeight = try AdvisorInputValidation.optionalBoundedValue(
            minimumWeight,
            field: "allocation.minimumWeight"
        )
        self.targetWeight = try AdvisorInputValidation.optionalBoundedValue(
            targetWeight,
            field: "allocation.targetWeight"
        )
        self.maximumWeight = try AdvisorInputValidation.optionalBoundedValue(
            maximumWeight,
            field: "allocation.maximumWeight"
        )
        self.status = try AdvisorInputValidation.boundedValue(status, field: "allocation.status")
        self.adjustmentToBoundary = try AdvisorInputValidation.optionalBoundedValue(
            adjustmentToBoundary,
            field: "allocation.adjustmentToBoundary"
        )
        self.adjustmentToTarget = try AdvisorInputValidation.optionalBoundedValue(
            adjustmentToTarget,
            field: "allocation.adjustmentToTarget"
        )
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id
        case category
        case currentWeight
        case minimumWeight
        case targetWeight
        case maximumWeight
        case status
        case adjustmentToBoundary
        case adjustmentToTarget
    }

    public init(from decoder: Decoder) throws {
        try AdvisorInputValidation.requireKnownKeys(
            decoder,
            allowed: CodingKeys.allCases.map(\.rawValue),
            requireAll: false,
            field: "allocation"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try container.decode(String.self, forKey: .id)
        let rawCurrentWeight = try container.decode(String.self, forKey: .currentWeight)
        let rawMinimumWeight = try container.decodeIfPresent(String.self, forKey: .minimumWeight)
        let rawTargetWeight = try container.decodeIfPresent(String.self, forKey: .targetWeight)
        let rawMaximumWeight = try container.decodeIfPresent(String.self, forKey: .maximumWeight)
        let rawStatus = try container.decode(String.self, forKey: .status)
        let rawAdjustmentToBoundary = try container.decodeIfPresent(
            String.self,
            forKey: .adjustmentToBoundary
        )
        let rawAdjustmentToTarget = try container.decodeIfPresent(String.self, forKey: .adjustmentToTarget)
        try self.init(
            category: container.decode(AssetCategory.self, forKey: .category),
            currentWeight: rawCurrentWeight,
            minimumWeight: rawMinimumWeight,
            targetWeight: rawTargetWeight,
            maximumWeight: rawMaximumWeight,
            status: rawStatus,
            adjustmentToBoundary: rawAdjustmentToBoundary,
            adjustmentToTarget: rawAdjustmentToTarget
        )
        guard rawID == id else { throw AdvisorInputError.derivedFieldMismatch("allocation.id") }
        try AdvisorInputValidation.requireCanonical(
            rawCurrentWeight,
            equals: currentWeight,
            field: "allocation.currentWeight"
        )
        try AdvisorInputValidation.requireCanonical(
            rawMinimumWeight,
            equals: minimumWeight,
            field: "allocation.minimumWeight"
        )
        try AdvisorInputValidation.requireCanonical(
            rawTargetWeight,
            equals: targetWeight,
            field: "allocation.targetWeight"
        )
        try AdvisorInputValidation.requireCanonical(
            rawMaximumWeight,
            equals: maximumWeight,
            field: "allocation.maximumWeight"
        )
        try AdvisorInputValidation.requireCanonical(rawStatus, equals: status, field: "allocation.status")
        try AdvisorInputValidation.requireCanonical(
            rawAdjustmentToBoundary,
            equals: adjustmentToBoundary,
            field: "allocation.adjustmentToBoundary"
        )
        try AdvisorInputValidation.requireCanonical(
            rawAdjustmentToTarget,
            equals: adjustmentToTarget,
            field: "allocation.adjustmentToTarget"
        )
    }
}

public struct AdvisorGoalFact: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: GoalKind
    public let priority: GoalPriority
    public let targetDate: FinancialDate
    public let fundingGap: String?
    public let suggestedMonthlyContribution: String?
    public let planStatus: String

    public init(
        id: String,
        kind: GoalKind,
        priority: GoalPriority,
        targetDate: FinancialDate,
        fundingGap: String?,
        suggestedMonthlyContribution: String?,
        planStatus: String
    ) throws {
        self.id = try AdvisorInputValidation.stableID(id, field: "goal.id")
        self.kind = kind
        self.priority = priority
        self.targetDate = targetDate
        self.fundingGap = try AdvisorInputValidation.optionalBoundedValue(
            fundingGap,
            field: "goal.fundingGap"
        )
        self.suggestedMonthlyContribution = try AdvisorInputValidation.optionalBoundedValue(
            suggestedMonthlyContribution,
            field: "goal.suggestedMonthlyContribution"
        )
        self.planStatus = try AdvisorInputValidation.boundedValue(planStatus, field: "goal.planStatus")
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id
        case kind
        case priority
        case targetDate
        case fundingGap
        case suggestedMonthlyContribution
        case planStatus
    }

    public init(from decoder: Decoder) throws {
        try AdvisorInputValidation.requireKnownKeys(
            decoder,
            allowed: CodingKeys.allCases.map(\.rawValue),
            requireAll: false,
            field: "goal"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try container.decode(String.self, forKey: .id)
        let rawFundingGap = try container.decodeIfPresent(String.self, forKey: .fundingGap)
        let rawSuggestedMonthlyContribution = try container.decodeIfPresent(
            String.self,
            forKey: .suggestedMonthlyContribution
        )
        let rawPlanStatus = try container.decode(String.self, forKey: .planStatus)
        try self.init(
            id: rawID,
            kind: container.decode(GoalKind.self, forKey: .kind),
            priority: container.decode(GoalPriority.self, forKey: .priority),
            targetDate: container.decode(AdvisorStrictFinancialDate.self, forKey: .targetDate).value,
            fundingGap: rawFundingGap,
            suggestedMonthlyContribution: rawSuggestedMonthlyContribution,
            planStatus: rawPlanStatus
        )
        try AdvisorInputValidation.requireCanonical(rawID, equals: id, field: "goal.id")
        try AdvisorInputValidation.requireCanonical(
            rawFundingGap,
            equals: fundingGap,
            field: "goal.fundingGap"
        )
        try AdvisorInputValidation.requireCanonical(
            rawSuggestedMonthlyContribution,
            equals: suggestedMonthlyContribution,
            field: "goal.suggestedMonthlyContribution"
        )
        try AdvisorInputValidation.requireCanonical(rawPlanStatus, equals: planStatus, field: "goal.planStatus")
    }
}

public struct AdvisorProposalTaskReference: Codable, Equatable, Sendable {
    public let id: String
    public let category: AssetCategory
    public let priority: ActionPlanPriority

    public init(id: String, category: AssetCategory, priority: ActionPlanPriority) throws {
        let validatedID = try AdvisorInputValidation.stableID(id, field: "proposal.task.id")
        let components = validatedID.split(separator: ":", omittingEmptySubsequences: false)
        guard components.count == 3,
              components[0] == "proposal",
              AdvisorInputValidation.isSHA256(String(components[1])),
              components[2] == category.rawValue else {
            throw AdvisorInputError.invalidField("proposal.task.id")
        }
        self.id = validatedID
        self.category = category
        self.priority = priority
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, category, priority }

    public init(from decoder: Decoder) throws {
        try AdvisorInputValidation.requireKnownKeys(
            decoder,
            allowed: CodingKeys.allCases.map(\.rawValue),
            requireAll: true,
            field: "proposal.task"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try container.decode(String.self, forKey: .id)
        try self.init(
            id: rawID,
            category: container.decode(AssetCategory.self, forKey: .category),
            priority: container.decode(ActionPlanPriority.self, forKey: .priority)
        )
        try AdvisorInputValidation.requireCanonical(rawID, equals: id, field: "proposal.task.id")
    }
}

public struct AdvisorProposalReference: Codable, Equatable, Sendable {
    public let fingerprint: String
    public let sourceLedgerRevision: Int
    public let formulaVersion: String
    public let tasks: [AdvisorProposalTaskReference]

    public init(
        fingerprint: String,
        sourceLedgerRevision: Int,
        formulaVersion: String,
        tasks: [AdvisorProposalTaskReference]
    ) throws {
        try self.init(
            fingerprint: fingerprint,
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: formulaVersion,
            tasks: tasks,
            requireCanonicalOrder: false
        )
    }

    private init(
        fingerprint: String,
        sourceLedgerRevision: Int,
        formulaVersion: String,
        tasks: [AdvisorProposalTaskReference],
        requireCanonicalOrder: Bool
    ) throws {
        guard AdvisorInputValidation.isSHA256(fingerprint) else {
            throw AdvisorInputError.invalidField("proposal.fingerprint")
        }
        guard sourceLedgerRevision >= 0 else {
            throw AdvisorInputError.invalidField("proposal.sourceLedgerRevision")
        }
        let validFormulaVersion = try AdvisorInputValidation.formulaVersion(
            formulaVersion,
            field: "proposal.formulaVersion"
        )
        guard tasks.count <= 24 else {
            throw AdvisorInputError.invalidCollection("proposal.tasks")
        }
        let canonicalTasks = tasks.sorted { $0.id < $1.id }
        guard Set(tasks.map(\.id)).count == tasks.count,
              Set(tasks.map(\.category)).count == tasks.count else {
            throw AdvisorInputError.invalidCollection("proposal.tasks")
        }
        guard tasks.allSatisfy({ $0.id == "proposal:\(fingerprint):\($0.category.rawValue)" }) else {
            throw AdvisorInputError.invalidField("proposal.tasks.id")
        }
        if requireCanonicalOrder, tasks != canonicalTasks {
            throw AdvisorInputError.nonCanonicalCollection("proposal.tasks")
        }

        self.fingerprint = fingerprint
        self.sourceLedgerRevision = sourceLedgerRevision
        self.formulaVersion = validFormulaVersion
        self.tasks = canonicalTasks
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case fingerprint
        case sourceLedgerRevision
        case formulaVersion
        case tasks
    }

    public init(from decoder: Decoder) throws {
        try AdvisorInputValidation.requireKnownKeys(
            decoder,
            allowed: CodingKeys.allCases.map(\.rawValue),
            requireAll: true,
            field: "proposal"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawFingerprint = try container.decode(String.self, forKey: .fingerprint)
        let rawFormulaVersion = try container.decode(String.self, forKey: .formulaVersion)
        try self.init(
            fingerprint: rawFingerprint,
            sourceLedgerRevision: container.decode(Int.self, forKey: .sourceLedgerRevision),
            formulaVersion: rawFormulaVersion,
            tasks: try AdvisorInputValidation.decodeBoundedArray(
                from: container,
                forKey: .tasks,
                limit: 24,
                field: "proposal.tasks"
            ),
            requireCanonicalOrder: true
        )
        try AdvisorInputValidation.requireCanonical(
            rawFingerprint,
            equals: fingerprint,
            field: "proposal.fingerprint"
        )
        try AdvisorInputValidation.requireCanonical(
            rawFormulaVersion,
            equals: formulaVersion,
            field: "proposal.formulaVersion"
        )
    }
}

struct AdvisorAnalysisInputDisclosureGroup: Equatable, Sendable, Identifiable {
    let title: String
    let fieldPaths: [String]
    let approvedIdentifiers: [String]

    var id: String { title }

    init(
        title: String,
        fieldPaths: [String],
        approvedIdentifiers: [String] = []
    ) {
        self.title = title
        self.fieldPaths = fieldPaths
        self.approvedIdentifiers = approvedIdentifiers
    }
}

enum AdvisorAnalysisInputDisclosure {
    static let valueDisclosure =
        "发送这些字段对应的脱敏数值、日期、布尔值和枚举状态，包括匿名 Account 数量、聚合占比、聚合金额、覆盖度与不透明证据 ID；不是只发送项目数量。"
    static let releaseBoundaryDisclosure =
        "如当天 Daily Brief 含有经过三重许可复核的官方资讯，最多发送 20 条、合计 24 KiB 的最小资讯事实；URL、作者、来源自由文本名称、许可文本和抓取元数据始终留在本地。"

    static let metricIDs: Set<String> = Set([
        "balance.totalAssets", "balance.totalLiabilities", "balance.netWorth",
        "cashFlow.stableMonthlyIncome", "cashFlow.variableMonthlyIncome",
        "cashFlow.totalIncome", "cashFlow.necessaryExpenses",
        "cashFlow.discretionaryExpenses", "cashFlow.monthlyDebtPayments",
        "cashFlow.totalExpenses", "cashFlow.netCashFlow",
        "health.emergencyFundMonths", "health.debtRatio",
        "health.debtServicePressure", "health.savingsRate",
        "return.timeWeighted", "return.moneyWeighted",
        "risk.volatility.annualized", "risk.volatility.sampleCount",
        "risk.volatility.frequency", "risk.volatility.scope",
        "risk.volatility.windowStart", "risk.volatility.windowEnd",
        "risk.drawdown.maximum", "risk.drawdown.observationCount",
        "risk.drawdown.scope", "risk.drawdown.windowStart", "risk.drawdown.windowEnd",
        "risk.contribution.portfolioVolatility", "risk.contribution.sampleCount",
        "concentration.largestShare", "concentration.hhi",
        "concentration.positiveExposureCount",
        "stress.baseline.totalAssets", "stress.baseline.totalLiabilities",
        "stress.baseline.netWorth", "stress.baseline.liquidAssets",
        "stress.baseline.monthlyIncome", "stress.baseline.necessaryExpenses",
        "stress.baseline.lifestyleExpenses", "stress.baseline.monthlyDebtPayments",
        "stress.baseline.debtServicePressure",
        "stress.stressed.totalAssets", "stress.stressed.totalLiabilities",
        "stress.stressed.netWorth", "stress.stressed.liquidAssets",
        "stress.stressed.monthlyIncome", "stress.stressed.necessaryExpenses",
        "stress.stressed.lifestyleExpenses", "stress.stressed.monthlyDebtPayments",
        "stress.stressed.debtServicePressure",
        "stress.impact.netWorthChange", "stress.impact.liquidityChange",
        "stress.impact.immediateLiquidityShortfall", "stress.impact.nominalGoalGap",
        "stress.impact.maximumSustainableDuration", "stress.impact.lifestyleRunway",
        "stress.impact.survivesScenarioDuration",
        "quality.severity.info.count", "quality.severity.warning.count",
        "quality.severity.critical.count",
        "quality.kind.missingCost.count", "quality.kind.missingValuation.count",
        "quality.kind.staleValuation.count", "quality.kind.missingExchangeRate.count",
        "quality.kind.orphanValuation.count",
        "account.active.count", "institution.active.count", "account.empty.count",
        "account.unassignedAsset.share", "account.cashAboveTarget.count",
        "account.cashAboveTarget.amount", "account.possibleDuplicatePair.count",
        "account.coverage.valuation.share", "account.coverage.exchangeRate.share",
        "account.gap.missingValuation.count", "account.gap.missingExchangeRate.count",
        "account.gap.cashAboveTargetEvaluation.count",
        "account.gap.cashAboveTargetExchangeRate.count",
    ]).union(AccountType.allCases.map { "account.type.\($0.rawValue).share" })
      .union(AccountPurpose.allCases.map { "account.purpose.\($0.rawValue).share" })

    static let opaqueAccountEvidencePatterns = [
        "account.maximum.evidence:<opaque-sha256>",
        "institution.maximum.evidence:<opaque-sha256>",
    ]

    static let accountMetricIdentifiers = metricIDs.filter {
        $0.hasPrefix("account.") || $0.hasPrefix("institution.")
    }.sorted() + opaqueAccountEvidencePatterns

    static func isOpaqueAccountEvidenceID(_ value: String) -> Bool {
        let prefixes = ["account.maximum.evidence:", "institution.maximum.evidence:"]
        guard let prefix = prefixes.first(where: value.hasPrefix) else { return false }
        let digest = value.dropFirst(prefix.count)
        return digest.utf8.count == 64 && digest.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    static func isAccountMetricID(_ value: String) -> Bool {
        isOpaqueAccountEvidenceID(value)
            || (metricIDs.contains(value)
                && (value.hasPrefix("account.") || value.hasPrefix("institution.")))
    }

    static func isAccountGapMetricID(_ value: String) -> Bool {
        value.hasPrefix("account.gap.") && metricIDs.contains(value)
    }

    static let groups: [AdvisorAnalysisInputDisclosureGroup] = [
        AdvisorAnalysisInputDisclosureGroup(
            title: "根元数据与审计",
            fieldPaths: [
                "schemaVersion", "sourceLedgerRevision", "formulaVersion",
                "reportingCurrency", "generatedAt", "canonicalDigest",
                "sentFieldNames", "sentFieldNames[]",
            ]
        ),
        AdvisorAnalysisInputDisclosureGroup(
            title: "匿名聚合指标",
            fieldPaths: [
                "metrics", "metrics[]", "metrics[].id", "metrics[].value", "metrics[].unit",
            ],
            approvedIdentifiers: metricIDs.filter {
                !$0.hasPrefix("account.") && !$0.hasPrefix("institution.")
            }.sorted()
        ),
        AdvisorAnalysisInputDisclosureGroup(
            title: "匿名 Account 洞察",
            fieldPaths: [
                "metrics", "metrics[]", "metrics[].id", "metrics[].value", "metrics[].unit",
            ],
            approvedIdentifiers: accountMetricIdentifiers
        ),
        AdvisorAnalysisInputDisclosureGroup(
            title: "类别配置",
            fieldPaths: [
                "allocations", "allocations[]", "allocations[].id", "allocations[].category",
                "allocations[].currentWeight", "allocations[].minimumWeight",
                "allocations[].targetWeight", "allocations[].maximumWeight",
                "allocations[].status", "allocations[].adjustmentToBoundary",
                "allocations[].adjustmentToTarget",
            ]
        ),
        AdvisorAnalysisInputDisclosureGroup(
            title: "匿名目标",
            fieldPaths: [
                "goals", "goals[]", "goals[].id", "goals[].kind", "goals[].priority",
                "goals[].targetDate", "goals[].targetDate.year", "goals[].targetDate.month",
                "goals[].targetDate.day", "goals[].fundingGap",
                "goals[].suggestedMonthlyContribution", "goals[].planStatus",
            ]
        ),
        AdvisorAnalysisInputDisclosureGroup(
            title: "确定性计划引用",
            fieldPaths: [
                "proposal", "proposal.fingerprint", "proposal.sourceLedgerRevision",
                "proposal.formulaVersion", "proposal.tasks", "proposal.tasks[]",
                "proposal.tasks[].id", "proposal.tasks[].category", "proposal.tasks[].priority",
            ]
        ),
        AdvisorAnalysisInputDisclosureGroup(
            title: "数据缺口、最小资讯事实与置信上限",
            fieldPaths: [
                "dataGapIDs", "dataGapIDs[]", "officialNewsItemIDs",
                "officialNewsItemIDs[]", "officialNewsFacts", "officialNewsFacts[]",
                "officialNewsFacts[].newsItemID", "officialNewsFacts[].title",
                "officialNewsFacts[].excerpt", "officialNewsFacts[].sourceID",
                "officialNewsFacts[].publishedAt", "officialNewsFacts[].relationships",
                "officialNewsFacts[].relationships[]",
                "officialNewsFacts[].relationships[].kind",
                "officialNewsFacts[].relationships[].strength",
                "officialNewsFacts[].relationships[].anonymousExposureID",
                "maximumAllowedConfidence",
            ]
        ),
    ]

    static let fieldPathAllowlist = Set(groups.flatMap(\.fieldPaths))
}

public struct AdvisorAnalysisInput: Encodable, Equatable, Sendable {
    public static let currentSchemaVersion = 2
    public static let versionOneSentFieldNames = [
        "allocations",
        "canonicalDigest",
        "dataGapIDs",
        "formulaVersion",
        "generatedAt",
        "goals",
        "maximumAllowedConfidence",
        "metrics",
        "officialNewsItemIDs",
        "proposal",
        "reportingCurrency",
        "schemaVersion",
        "sentFieldNames",
        "sourceLedgerRevision"
    ]
    public static let versionTwoSentFieldNames = [
        "allocations",
        "canonicalDigest",
        "dataGapIDs",
        "formulaVersion",
        "generatedAt",
        "goals",
        "maximumAllowedConfidence",
        "metrics",
        "officialNewsFacts",
        "proposal",
        "reportingCurrency",
        "schemaVersion",
        "sentFieldNames",
        "sourceLedgerRevision"
    ]

    public let schemaVersion: Int
    public let sourceLedgerRevision: Int
    public let formulaVersion: String
    public let reportingCurrency: Currency
    public let generatedAt: Date
    public let metrics: [AdvisorMetric]
    public let allocations: [AdvisorAllocationFact]
    public let goals: [AdvisorGoalFact]
    public let dataGapIDs: [String]
    public let proposal: AdvisorProposalReference?
    public let officialNewsItemIDs: [String]
    public let officialNewsFacts: [AdvisorOfficialNewsFact]
    public let maximumAllowedConfidence: Double
    public let sentFieldNames: [String]
    public let canonicalDigest: String

    init(
        authorization: AdvisorInputBuildAuthorization,
        sourceLedgerRevision: Int,
        formulaVersion: String,
        reportingCurrency: Currency,
        generatedAt: Date,
        metrics: [AdvisorMetric],
        allocations: [AdvisorAllocationFact],
        goals: [AdvisorGoalFact],
        dataGapIDs: [String],
        proposal: AdvisorProposalReference?,
        officialNewsItemIDs: [String],
        officialNewsFacts: [AdvisorOfficialNewsFact],
        maximumAllowedConfidence: Double
    ) throws {
        _ = authorization
        try self.init(
            schemaVersion: officialNewsFacts.isEmpty ? 1 : Self.currentSchemaVersion,
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: formulaVersion,
            reportingCurrency: reportingCurrency,
            generatedAt: generatedAt,
            metrics: metrics,
            allocations: allocations,
            goals: goals,
            dataGapIDs: dataGapIDs,
            proposal: proposal,
            officialNewsItemIDs: officialNewsItemIDs,
            officialNewsFacts: officialNewsFacts,
            maximumAllowedConfidence: maximumAllowedConfidence,
            sentFieldNames: officialNewsFacts.isEmpty
                ? Self.versionOneSentFieldNames : Self.versionTwoSentFieldNames,
            suppliedDigest: nil,
            requireCanonicalOrder: false
        )
    }

    private init(
        schemaVersion: Int,
        sourceLedgerRevision: Int,
        formulaVersion: String,
        reportingCurrency: Currency,
        generatedAt: Date,
        metrics: [AdvisorMetric],
        allocations: [AdvisorAllocationFact],
        goals: [AdvisorGoalFact],
        dataGapIDs: [String],
        proposal: AdvisorProposalReference?,
        officialNewsItemIDs: [String],
        officialNewsFacts: [AdvisorOfficialNewsFact],
        maximumAllowedConfidence: Double,
        sentFieldNames: [String],
        suppliedDigest: String?,
        requireCanonicalOrder: Bool
    ) throws {
        guard schemaVersion == 1 || schemaVersion == Self.currentSchemaVersion else {
            throw AdvisorInputError.unsupportedSchemaVersion(schemaVersion)
        }
        guard sourceLedgerRevision >= 0 else {
            throw AdvisorInputError.invalidField("sourceLedgerRevision")
        }
        let validFormulaVersion = try AdvisorInputValidation.formulaVersion(
            formulaVersion,
            field: "formulaVersion"
        )
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw AdvisorInputError.invalidField("generatedAt")
        }
        try AdvisorMaximumConfidenceValidator.validate(maximumAllowedConfidence)
        guard metrics.count <= 200 else {
            throw AdvisorInputError.invalidCollection("metrics")
        }
        guard allocations.count <= AssetCategory.allCases.count else {
            throw AdvisorInputError.invalidCollection("allocations")
        }
        guard goals.count <= 100 else {
            throw AdvisorInputError.invalidCollection("goals")
        }
        guard dataGapIDs.count <= 100 else {
            throw AdvisorInputError.invalidCollection("dataGapIDs")
        }
        guard officialNewsItemIDs.count <= 20, officialNewsFacts.count <= 20 else {
            throw AdvisorInputError.invalidCollection("officialNewsItemIDs")
        }
        guard dataGapIDs.allSatisfy({ AdvisorInputValidation.isStableID($0) }) else {
            throw AdvisorInputError.invalidField("dataGapIDs")
        }
        guard officialNewsItemIDs.allSatisfy(AdvisorInputValidation.isSHA256) else {
            throw AdvisorInputError.invalidField("officialNewsItemIDs")
        }
        let factIDs = officialNewsFacts.map(\.newsItemID)
        guard Set(factIDs).count == factIDs.count else {
            throw AdvisorInputError.invalidCollection("officialNewsFacts")
        }
        if schemaVersion == 1 {
            guard officialNewsFacts.isEmpty else {
                throw AdvisorInputError.invalidCollection("officialNewsFacts")
            }
        } else {
            guard !officialNewsFacts.isEmpty,
                  officialNewsItemIDs.isEmpty || officialNewsItemIDs == factIDs else {
                throw AdvisorInputError.invalidCollection("officialNewsItemIDs")
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .millisecondsSince1970
            guard try encoder.encode(officialNewsFacts).count
                    <= AdvisorNewsEvidenceBuilder.maximumCloudNewsBytes else {
                throw AdvisorInputError.invalidCollection("officialNewsFacts")
            }
        }
        if let proposal {
            guard proposal.sourceLedgerRevision == sourceLedgerRevision else {
                throw AdvisorInputError.invalidField("proposal.sourceLedgerRevision")
            }
            guard proposal.formulaVersion == validFormulaVersion else {
                throw AdvisorInputError.invalidField("proposal.formulaVersion")
            }
        }
        let expectedSentFieldNames = schemaVersion == 1
            ? Self.versionOneSentFieldNames : Self.versionTwoSentFieldNames
        guard sentFieldNames == expectedSentFieldNames else {
            throw AdvisorInputError.derivedFieldMismatch("sentFieldNames")
        }

        let canonicalMetrics = metrics.sorted { $0.id < $1.id }
        let canonicalAllocations = allocations.sorted { $0.category.rawValue < $1.category.rawValue }
        let canonicalGoals = goals.sorted { $0.id < $1.id }
        let canonicalDataGapIDs = dataGapIDs.sorted()
        let canonicalOfficialNewsItemIDs = schemaVersion == 1
            ? officialNewsItemIDs.sorted() : factIDs
        guard Set(metrics.map(\.id)).count == metrics.count else {
            throw AdvisorInputError.invalidCollection("metrics")
        }
        guard Set(allocations.map(\.category)).count == allocations.count else {
            throw AdvisorInputError.invalidCollection("allocations")
        }
        guard Set(goals.map(\.id)).count == goals.count else {
            throw AdvisorInputError.invalidCollection("goals")
        }
        guard Set(dataGapIDs).count == dataGapIDs.count else {
            throw AdvisorInputError.invalidCollection("dataGapIDs")
        }
        guard Set(officialNewsItemIDs).count == officialNewsItemIDs.count else {
            throw AdvisorInputError.invalidCollection("officialNewsItemIDs")
        }
        if requireCanonicalOrder {
            guard metrics == canonicalMetrics else {
                throw AdvisorInputError.nonCanonicalCollection("metrics")
            }
            guard allocations == canonicalAllocations else {
                throw AdvisorInputError.nonCanonicalCollection("allocations")
            }
            guard goals == canonicalGoals else {
                throw AdvisorInputError.nonCanonicalCollection("goals")
            }
            guard dataGapIDs == canonicalDataGapIDs else {
                throw AdvisorInputError.nonCanonicalCollection("dataGapIDs")
            }
            guard officialNewsItemIDs == canonicalOfficialNewsItemIDs else {
                throw AdvisorInputError.nonCanonicalCollection("officialNewsItemIDs")
            }
        }

        self.schemaVersion = schemaVersion
        self.sourceLedgerRevision = sourceLedgerRevision
        self.formulaVersion = validFormulaVersion
        self.reportingCurrency = reportingCurrency
        self.generatedAt = generatedAt
        self.metrics = canonicalMetrics
        self.allocations = canonicalAllocations
        self.goals = canonicalGoals
        self.dataGapIDs = canonicalDataGapIDs
        self.proposal = proposal
        self.officialNewsItemIDs = canonicalOfficialNewsItemIDs
        self.officialNewsFacts = officialNewsFacts
        self.maximumAllowedConfidence = maximumAllowedConfidence
        self.sentFieldNames = expectedSentFieldNames
        self.canonicalDigest = try Self.digest(CanonicalPayload(
            schemaVersion: schemaVersion,
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: validFormulaVersion,
            reportingCurrency: reportingCurrency,
            generatedAt: generatedAt,
            metrics: canonicalMetrics,
            allocations: canonicalAllocations,
            goals: canonicalGoals,
            dataGapIDs: canonicalDataGapIDs,
            proposal: proposal,
            officialNewsItemIDs: canonicalOfficialNewsItemIDs,
            officialNewsFacts: schemaVersion == 1 ? nil : officialNewsFacts,
            maximumAllowedConfidence: maximumAllowedConfidence,
            sentFieldNames: expectedSentFieldNames
        ))
        if let suppliedDigest, suppliedDigest != canonicalDigest {
            throw AdvisorInputError.derivedFieldMismatch("canonicalDigest")
        }
    }

    private struct CanonicalPayload: Codable {
        let schemaVersion: Int
        let sourceLedgerRevision: Int
        let formulaVersion: String
        let reportingCurrency: Currency
        let generatedAt: Date
        let metrics: [AdvisorMetric]
        let allocations: [AdvisorAllocationFact]
        let goals: [AdvisorGoalFact]
        let dataGapIDs: [String]
        let proposal: AdvisorProposalReference?
        let officialNewsItemIDs: [String]
        let officialNewsFacts: [AdvisorOfficialNewsFact]?
        let maximumAllowedConfidence: Double
        let sentFieldNames: [String]

        private enum CodingKeys: String, CodingKey {
            case schemaVersion
            case sourceLedgerRevision
            case formulaVersion
            case reportingCurrency
            case generatedAt
            case metrics
            case allocations
            case goals
            case dataGapIDs
            case proposal
            case officialNewsItemIDs
            case officialNewsFacts
            case maximumAllowedConfidence
            case sentFieldNames
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(schemaVersion, forKey: .schemaVersion)
            try container.encode(sourceLedgerRevision, forKey: .sourceLedgerRevision)
            try container.encode(formulaVersion, forKey: .formulaVersion)
            try container.encode(reportingCurrency, forKey: .reportingCurrency)
            try container.encode(generatedAt, forKey: .generatedAt)
            try container.encode(metrics, forKey: .metrics)
            try container.encode(allocations, forKey: .allocations)
            try container.encode(goals, forKey: .goals)
            try container.encode(dataGapIDs, forKey: .dataGapIDs)
            try container.encode(proposal, forKey: .proposal)
            if let officialNewsFacts {
                try container.encode(officialNewsFacts, forKey: .officialNewsFacts)
            } else {
                try container.encode(officialNewsItemIDs, forKey: .officialNewsItemIDs)
            }
            try container.encode(maximumAllowedConfidence, forKey: .maximumAllowedConfidence)
            try container.encode(sentFieldNames, forKey: .sentFieldNames)
        }
    }

    private static func digest(_ payload: CanonicalPayload) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let data = try encoder.encode(payload)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func replacingOfficialNewsFacts(
        _ facts: [AdvisorOfficialNewsFact]
    ) throws -> AdvisorAnalysisInput {
        try AdvisorAnalysisInput(
            schemaVersion: facts.isEmpty ? 1 : Self.currentSchemaVersion,
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: formulaVersion,
            reportingCurrency: reportingCurrency,
            generatedAt: generatedAt,
            metrics: metrics,
            allocations: allocations,
            goals: goals,
            dataGapIDs: dataGapIDs,
            proposal: proposal,
            officialNewsItemIDs: [],
            officialNewsFacts: facts,
            maximumAllowedConfidence: maximumAllowedConfidence,
            sentFieldNames: facts.isEmpty
                ? Self.versionOneSentFieldNames : Self.versionTwoSentFieldNames,
            suppliedDigest: nil,
            requireCanonicalOrder: false
        )
    }

    func applyingNewsCoverage(_ coverage: AdvisorNewsCoverage) throws -> AdvisorAnalysisInput {
        try AdvisorAnalysisInput(
            schemaVersion: schemaVersion,
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: formulaVersion,
            reportingCurrency: reportingCurrency,
            generatedAt: generatedAt,
            metrics: metrics,
            allocations: allocations,
            goals: goals,
            dataGapIDs: Array(Set(dataGapIDs + coverage.advisorDataGapIDs)).sorted(),
            proposal: proposal,
            officialNewsItemIDs: officialNewsItemIDs,
            officialNewsFacts: officialNewsFacts,
            maximumAllowedConfidence: min(
                maximumAllowedConfidence,
                coverage.advisorConfidenceCeiling
            ),
            sentFieldNames: sentFieldNames,
            suppliedDigest: nil,
            requireCanonicalOrder: false
        )
    }

    func semanticDigest() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let data = try encoder.encode(SemanticPayload(
            digestSchemaVersion: 1,
            schemaVersion: schemaVersion,
            formulaVersion: formulaVersion,
            reportingCurrency: reportingCurrency,
            metrics: metrics,
            allocations: allocations,
            goals: goals,
            dataGapIDs: dataGapIDs,
            proposal: proposal.map(SemanticProposal.init),
            officialNewsItemIDs: officialNewsItemIDs,
            officialNewsFacts: schemaVersion == 1 ? nil : officialNewsFacts,
            maximumAllowedConfidence: maximumAllowedConfidence,
            sentFieldNames: sentFieldNames
        ))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private struct SemanticPayload: Encodable {
        let digestSchemaVersion: Int
        let schemaVersion: Int
        let formulaVersion: String
        let reportingCurrency: Currency
        let metrics: [AdvisorMetric]
        let allocations: [AdvisorAllocationFact]
        let goals: [AdvisorGoalFact]
        let dataGapIDs: [String]
        let proposal: SemanticProposal?
        let officialNewsItemIDs: [String]
        let officialNewsFacts: [AdvisorOfficialNewsFact]?
        let maximumAllowedConfidence: Double
        let sentFieldNames: [String]
    }

    private struct SemanticProposal: Encodable {
        let formulaVersion: String
        let tasks: [SemanticProposalTask]

        init(_ proposal: AdvisorProposalReference) {
            formulaVersion = proposal.formulaVersion
            tasks = proposal.tasks.map(SemanticProposalTask.init)
        }
    }

    private struct SemanticProposalTask: Encodable {
        let category: AssetCategory
        let priority: ActionPlanPriority

        init(_ task: AdvisorProposalTaskReference) {
            category = task.category
            priority = task.priority
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion
        case sourceLedgerRevision
        case formulaVersion
        case reportingCurrency
        case generatedAt
        case metrics
        case allocations
        case goals
        case dataGapIDs
        case proposal
        case officialNewsItemIDs
        case officialNewsFacts
        case maximumAllowedConfidence
        case sentFieldNames
        case canonicalDigest
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(sourceLedgerRevision, forKey: .sourceLedgerRevision)
        try container.encode(formulaVersion, forKey: .formulaVersion)
        try container.encode(reportingCurrency, forKey: .reportingCurrency)
        try container.encode(generatedAt, forKey: .generatedAt)
        try container.encode(metrics, forKey: .metrics)
        try container.encode(allocations, forKey: .allocations)
        try container.encode(goals, forKey: .goals)
        try container.encode(dataGapIDs, forKey: .dataGapIDs)
        try container.encode(proposal, forKey: .proposal)
        if schemaVersion == 1 {
            try container.encode(officialNewsItemIDs, forKey: .officialNewsItemIDs)
        } else {
            try container.encode(officialNewsFacts, forKey: .officialNewsFacts)
        }
        try container.encode(maximumAllowedConfidence, forKey: .maximumAllowedConfidence)
        try container.encode(sentFieldNames, forKey: .sentFieldNames)
        try container.encode(canonicalDigest, forKey: .canonicalDigest)
    }
}

enum AdvisorMaximumConfidenceValidator {
    static func validate(_ value: Double) throws {
        guard value.isFinite,
              (0...0.8).contains(value),
              !(value == 0 && value.sign == .minus) else {
            throw AdvisorInputError.invalidField("maximumAllowedConfidence")
        }
    }
}

private enum AdvisorInputValidation {
    static func requireKnownKeys(
        _ decoder: Decoder,
        allowed: [String],
        requireAll: Bool,
        field: String
    ) throws {
        let container = try decoder.container(keyedBy: AdvisorDynamicCodingKey.self)
        let actual = Set(container.allKeys.map(\.stringValue))
        let expected = Set(allowed)
        guard actual.isSubset(of: expected), !requireAll || actual == expected else {
            throw AdvisorInputError.invalidField("\(field).codingKeys")
        }
    }

    static func decodeBoundedArray<Element: Decodable, Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key,
        limit: Int,
        field: String
    ) throws -> [Element] {
        var unkeyed = try container.nestedUnkeyedContainer(forKey: key)
        var values: [Element] = []
        values.reserveCapacity(min(unkeyed.count ?? 0, limit))
        while !unkeyed.isAtEnd {
            guard values.count < limit else {
                throw AdvisorInputError.invalidCollection(field)
            }
            values.append(try unkeyed.decode(Element.self))
        }
        return values
    }

    static func requireCanonical(_ raw: String, equals normalized: String, field: String) throws {
        guard raw == normalized else {
            throw AdvisorInputError.invalidField(field)
        }
    }

    static func requireCanonical(_ raw: String?, equals normalized: String?, field: String) throws {
        guard raw == normalized else {
            throw AdvisorInputError.invalidField(field)
        }
    }

    static func stableID(_ value: String, field: String) throws -> String {
        guard isStableID(value) else {
            throw AdvisorInputError.invalidField(field)
        }
        return value
    }

    static func isStableID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...128).contains(bytes.count) else { return false }
        return bytes.allSatisfy { byte in
            (65...90).contains(byte)
                || (97...122).contains(byte)
                || (48...57).contains(byte)
                || byte == 46
                || byte == 95
                || byte == 58
                || byte == 45
        }
    }

    static func boundedValue(_ value: String, field: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...128).contains(trimmed.utf8.count),
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              trimmed.rangeOfCharacter(from: .newlines) == nil else {
            throw AdvisorInputError.invalidField(field)
        }
        return trimmed
    }

    static func optionalBoundedValue(_ value: String?, field: String) throws -> String? {
        guard let value else { return nil }
        return try boundedValue(value, field: field)
    }

    static func formulaVersion(_ value: String, field: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...128).contains(trimmed.utf8.count),
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              trimmed.rangeOfCharacter(from: .newlines) == nil else {
            throw AdvisorInputError.invalidField(field)
        }
        return trimmed
    }

    static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }
}

private struct AdvisorDynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

private struct AdvisorStrictFinancialDate: Decodable {
    let value: FinancialDate

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case year
        case month
        case day
    }

    init(from decoder: Decoder) throws {
        try AdvisorInputValidation.requireKnownKeys(
            decoder,
            allowed: CodingKeys.allCases.map(\.rawValue),
            requireAll: true,
            field: "goal.targetDate"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = try FinancialDate(
            year: container.decode(Int.self, forKey: .year),
            month: container.decode(Int.self, forKey: .month),
            day: container.decode(Int.self, forKey: .day)
        )
    }
}

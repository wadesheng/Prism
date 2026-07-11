import CryptoKit
import Foundation

public enum ActionPlanError: Error, Equatable, Sendable {
    case invalidCategorySnapshot
    case invalidDateOrder
    case invalidStatusUpdatedAt
    case statusTimeMovedBackward
    case invalidPlan
    case invalidReview
    case invalidHistory
    case duplicateProposalFingerprint
    case historyFull
}

public enum ActionPlanTaskStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case pending
    case inProgress
    case completed
    case skipped
}

public enum ActionPlanPriority: String, CaseIterable, Codable, Hashable, Sendable {
    case low
    case medium
    case high
    case critical
}

public enum ActionPlanDirection: String, CaseIterable, Codable, Hashable, Sendable {
    case increase
    case decrease
}

enum ActionPlanFingerprint {
    private struct Payload: Codable {
        let sourceLedgerRevision: Int
        let reportingCurrency: Currency
        let allocationPolicyID: UUID
        let formulaVersion: String
        let tasks: [TaskPayload]
    }

    private struct TaskPayload: Codable {
        let snapshot: ActionPlanCategorySnapshot
        let priority: ActionPlanPriority
    }

    static func make(
        revision: Int,
        currency: Currency,
        policyID: UUID,
        formulaVersion: String,
        tasks: [(ActionPlanCategorySnapshot, ActionPlanPriority)]
    ) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Payload(
            sourceLedgerRevision: revision,
            reportingCurrency: currency,
            allocationPolicyID: policyID,
            formulaVersion: formulaVersion,
            tasks: tasks.map { TaskPayload(snapshot: $0.0, priority: $0.1) }
        ))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

public struct ActionPlanCategorySnapshot: Codable, Equatable, Sendable {
    public let category: AssetCategory
    public let currentValue: Money
    public let currentWeight: Decimal
    public let minimumWeight: Decimal
    public let targetWeight: Decimal
    public let maximumWeight: Decimal
    public let minimumValue: Money
    public let targetValue: Money
    public let maximumValue: Money
    public let status: AllocationRangeStatus
    public let adjustmentToNearestBoundary: Money
    public let adjustmentToTarget: Money

    public init(metric: CategoryRebalancingMetric) throws {
        try self.init(
            category: metric.category,
            currentValue: metric.currentValue,
            currentWeight: metric.currentWeight,
            minimumWeight: metric.minimumWeight,
            targetWeight: metric.targetWeight,
            maximumWeight: metric.maximumWeight,
            minimumValue: metric.minimumValue,
            targetValue: metric.targetValue,
            maximumValue: metric.maximumValue,
            status: metric.status,
            adjustmentToNearestBoundary: metric.adjustmentToNearestBoundary,
            adjustmentToTarget: metric.adjustmentToTarget
        )
    }

    private init(
        category: AssetCategory,
        currentValue: Money,
        currentWeight: Decimal,
        minimumWeight: Decimal,
        targetWeight: Decimal,
        maximumWeight: Decimal,
        minimumValue: Money,
        targetValue: Money,
        maximumValue: Money,
        status: AllocationRangeStatus,
        adjustmentToNearestBoundary: Money,
        adjustmentToTarget: Money
    ) throws {
        let currency = currentValue.currency
        guard Self.isValidWeight(currentWeight),
              Self.isValidWeight(minimumWeight),
              Self.isValidWeight(targetWeight),
              Self.isValidWeight(maximumWeight),
              minimumWeight <= targetWeight,
              targetWeight <= maximumWeight,
              currentValue.amount >= .zero,
              minimumValue.amount >= .zero,
              targetValue.amount >= .zero,
              maximumValue.amount >= .zero,
              minimumValue.amount <= targetValue.amount,
              targetValue.amount <= maximumValue.amount,
              minimumValue.currency == currency,
              targetValue.currency == currency,
              maximumValue.currency == currency,
              adjustmentToNearestBoundary.currency == currency,
              adjustmentToTarget.currency == currency else {
            throw ActionPlanError.invalidCategorySnapshot
        }

        let expectedStatus: AllocationRangeStatus
        if currentWeight < minimumWeight {
            expectedStatus = .belowMinimum
        } else if currentWeight > maximumWeight {
            expectedStatus = .aboveMaximum
        } else {
            expectedStatus = .withinRange
        }

        guard status == expectedStatus,
              adjustmentToTarget == (try? targetValue.subtracting(currentValue)) else {
            throw ActionPlanError.invalidCategorySnapshot
        }

        let expectedBoundary: Money
        switch status {
        case .belowMinimum:
            guard let value = try? minimumValue.subtracting(currentValue) else {
                throw ActionPlanError.invalidCategorySnapshot
            }
            expectedBoundary = value
        case .withinRange:
            expectedBoundary = .zero(currency: currency)
        case .aboveMaximum:
            guard let value = try? maximumValue.subtracting(currentValue) else {
                throw ActionPlanError.invalidCategorySnapshot
            }
            expectedBoundary = value
        }
        guard adjustmentToNearestBoundary == expectedBoundary else {
            throw ActionPlanError.invalidCategorySnapshot
        }

        self.category = category
        self.currentValue = currentValue
        self.currentWeight = currentWeight
        self.minimumWeight = minimumWeight
        self.targetWeight = targetWeight
        self.maximumWeight = maximumWeight
        self.minimumValue = minimumValue
        self.targetValue = targetValue
        self.maximumValue = maximumValue
        self.status = status
        self.adjustmentToNearestBoundary = adjustmentToNearestBoundary
        self.adjustmentToTarget = adjustmentToTarget
    }

    private enum CodingKeys: String, CodingKey {
        case category
        case currentValue
        case currentWeight
        case minimumWeight
        case targetWeight
        case maximumWeight
        case minimumValue
        case targetValue
        case maximumValue
        case status
        case adjustmentToNearestBoundary
        case adjustmentToTarget
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            category: container.decode(AssetCategory.self, forKey: .category),
            currentValue: container.decode(Money.self, forKey: .currentValue),
            currentWeight: container.decode(Decimal.self, forKey: .currentWeight),
            minimumWeight: container.decode(Decimal.self, forKey: .minimumWeight),
            targetWeight: container.decode(Decimal.self, forKey: .targetWeight),
            maximumWeight: container.decode(Decimal.self, forKey: .maximumWeight),
            minimumValue: container.decode(Money.self, forKey: .minimumValue),
            targetValue: container.decode(Money.self, forKey: .targetValue),
            maximumValue: container.decode(Money.self, forKey: .maximumValue),
            status: container.decode(AllocationRangeStatus.self, forKey: .status),
            adjustmentToNearestBoundary: container.decode(
                Money.self,
                forKey: .adjustmentToNearestBoundary
            ),
            adjustmentToTarget: container.decode(Money.self, forKey: .adjustmentToTarget)
        )
    }

    private static func isValidWeight(_ value: Decimal) -> Bool {
        !value.isNaN && value >= .zero && value <= 1
    }
}

public struct ActionPlanTask: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let categorySnapshot: ActionPlanCategorySnapshot
    public let priority: ActionPlanPriority
    public let status: ActionPlanTaskStatus
    public let statusUpdatedAt: Date
    public let targetDate: FinancialDate
    public let reviewDate: FinancialDate

    public var direction: ActionPlanDirection {
        switch categorySnapshot.status {
        case .belowMinimum:
            return .increase
        case .aboveMaximum:
            return .decrease
        case .withinRange:
            preconditionFailure("Validated action plan tasks cannot use an in-range category")
        }
    }

    public init(
        id: UUID,
        categorySnapshot: ActionPlanCategorySnapshot,
        priority: ActionPlanPriority,
        status: ActionPlanTaskStatus,
        statusUpdatedAt: Date,
        targetDate: FinancialDate,
        reviewDate: FinancialDate
    ) throws {
        guard categorySnapshot.status != .withinRange else {
            throw ActionPlanError.invalidCategorySnapshot
        }
        guard BusinessDateValidator.isSupportedUTCInstant(statusUpdatedAt) else {
            throw ActionPlanError.invalidStatusUpdatedAt
        }
        guard Self.dateKey(reviewDate) <= Self.dateKey(targetDate) else {
            throw ActionPlanError.invalidDateOrder
        }

        self.id = id
        self.categorySnapshot = categorySnapshot
        self.priority = priority
        self.status = status
        self.statusUpdatedAt = statusUpdatedAt
        self.targetDate = targetDate
        self.reviewDate = reviewDate
    }

    public func updatingStatus(
        _ status: ActionPlanTaskStatus,
        at changedAt: Date
    ) throws -> ActionPlanTask {
        guard BusinessDateValidator.isSupportedUTCInstant(changedAt) else {
            throw ActionPlanError.invalidStatusUpdatedAt
        }
        guard changedAt >= statusUpdatedAt else {
            throw ActionPlanError.statusTimeMovedBackward
        }
        return try ActionPlanTask(
            id: id,
            categorySnapshot: categorySnapshot,
            priority: priority,
            status: status,
            statusUpdatedAt: changedAt,
            targetDate: targetDate,
            reviewDate: reviewDate
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case categorySnapshot
        case priority
        case status
        case statusUpdatedAt
        case targetDate
        case reviewDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            categorySnapshot: container.decode(
                ActionPlanCategorySnapshot.self,
                forKey: .categorySnapshot
            ),
            priority: container.decode(ActionPlanPriority.self, forKey: .priority),
            status: container.decode(ActionPlanTaskStatus.self, forKey: .status),
            statusUpdatedAt: container.decode(Date.self, forKey: .statusUpdatedAt),
            targetDate: container.decode(FinancialDate.self, forKey: .targetDate),
            reviewDate: container.decode(FinancialDate.self, forKey: .reviewDate)
        )
    }

    private static func dateKey(_ date: FinancialDate) -> Int {
        (date.year * 10_000) + (date.month * 100) + date.day
    }
}

public enum ActionPlanReviewGap: String, CaseIterable, Codable, Hashable, Sendable {
    case attributionUnavailable
    case reportingCurrencyChanged
    case allocationPolicyChanged
    case categoryUnavailable
    case criticalDataQuality
}

public struct ActionPlanTaskStatusFact: Codable, Equatable, Hashable, Sendable {
    public let taskID: UUID
    public let status: ActionPlanTaskStatus

    public init(taskID: UUID, status: ActionPlanTaskStatus) {
        self.taskID = taskID
        self.status = status
    }
}

public struct ActionPlanDataQualitySummary: Codable, Equatable, Sendable {
    public let criticalCount: Int
    public let warningCount: Int
    public let infoCount: Int

    public init(criticalCount: Int, warningCount: Int, infoCount: Int) throws {
        guard criticalCount >= 0, warningCount >= 0, infoCount >= 0 else {
            throw ActionPlanError.invalidPlan
        }
        self.criticalCount = criticalCount
        self.warningCount = warningCount
        self.infoCount = infoCount
    }

    private enum CodingKeys: String, CodingKey {
        case criticalCount
        case warningCount
        case infoCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            criticalCount: container.decode(Int.self, forKey: .criticalCount),
            warningCount: container.decode(Int.self, forKey: .warningCount),
            infoCount: container.decode(Int.self, forKey: .infoCount)
        )
    }
}

public enum ActionPlanDataGap: String, CaseIterable, Codable, Hashable, Sendable {
    case staleData
    case criticalDataQuality
    case executionEvidenceMissing
}

public struct ActionPlanCategoryChange: Codable, Equatable, Sendable {
    public let category: AssetCategory
    public let valueChange: Money
    public let weightChange: Decimal
    public let returnedToRange: Bool

    public init(
        category: AssetCategory,
        valueChange: Money,
        weightChange: Decimal,
        returnedToRange: Bool
    ) throws {
        guard !weightChange.isNaN else {
            throw ActionPlanError.invalidReview
        }
        self.category = category
        self.valueChange = valueChange
        self.weightChange = weightChange
        self.returnedToRange = returnedToRange
    }

    private enum CodingKeys: String, CodingKey {
        case category
        case valueChange
        case weightChange
        case returnedToRange
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            category: container.decode(AssetCategory.self, forKey: .category),
            valueChange: container.decode(Money.self, forKey: .valueChange),
            weightChange: container.decode(Decimal.self, forKey: .weightChange),
            returnedToRange: container.decode(Bool.self, forKey: .returnedToRange)
        )
    }
}

public struct ActionPlanReview: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let reviewedAt: Date
    public let sourceLedgerRevision: Int
    public let restoredAtLedgerRevision: Int?
    public let taskStatuses: [ActionPlanTaskStatusFact]
    public let currentCategories: [ActionPlanCategorySnapshot]
    public let changes: [ActionPlanCategoryChange]
    public let gaps: [ActionPlanReviewGap]

    public init(
        id: UUID,
        reviewedAt: Date,
        sourceLedgerRevision: Int,
        taskStatuses: [ActionPlanTaskStatusFact],
        currentCategories: [ActionPlanCategorySnapshot],
        changes: [ActionPlanCategoryChange],
        gaps: [ActionPlanReviewGap],
        originalTasks: [ActionPlanTask],
        restoredAtLedgerRevision: Int? = nil
    ) throws {
        try self.init(
            id: id,
            reviewedAt: reviewedAt,
            sourceLedgerRevision: sourceLedgerRevision,
            taskStatuses: taskStatuses,
            currentCategories: currentCategories,
            changes: changes,
            gaps: gaps,
            restoredAtLedgerRevision: restoredAtLedgerRevision
        )
        try validate(against: originalTasks)
    }

    private init(
        id: UUID,
        reviewedAt: Date,
        sourceLedgerRevision: Int,
        taskStatuses: [ActionPlanTaskStatusFact],
        currentCategories: [ActionPlanCategorySnapshot],
        changes: [ActionPlanCategoryChange],
        gaps: [ActionPlanReviewGap],
        restoredAtLedgerRevision: Int?
    ) throws {
        guard gaps.contains(.attributionUnavailable) else {
            throw ActionPlanError.invalidReview
        }
        let hasCompatibilityGap = gaps.contains(.reportingCurrencyChanged)
            || gaps.contains(.allocationPolicyChanged)
        if hasCompatibilityGap,
           (!currentCategories.isEmpty || !changes.isEmpty || gaps.contains(.categoryUnavailable)) {
            throw ActionPlanError.invalidReview
        }
        if currentCategories.isEmpty,
           !gaps.contains(.categoryUnavailable),
           !gaps.contains(.reportingCurrencyChanged),
           !gaps.contains(.allocationPolicyChanged) {
            throw ActionPlanError.invalidReview
        }
        guard BusinessDateValidator.isSupportedUTCInstant(reviewedAt),
              sourceLedgerRevision >= 0,
              restoredAtLedgerRevision.map({ $0 >= 0 }) ?? true,
              Self.isCanonicalUnique(taskStatuses, key: { $0.taskID.uuidString }),
              Self.isCanonicalUnique(currentCategories, key: { $0.category.rawValue }),
              Self.isCanonicalUnique(changes, key: { $0.category.rawValue }),
              Self.isCanonicalUnique(gaps, key: { $0.rawValue }) else {
            throw ActionPlanError.invalidReview
        }
        self.id = id
        self.reviewedAt = reviewedAt
        self.sourceLedgerRevision = sourceLedgerRevision
        self.restoredAtLedgerRevision = restoredAtLedgerRevision
        self.taskStatuses = taskStatuses
        self.currentCategories = currentCategories
        self.changes = changes
        self.gaps = gaps
    }

    fileprivate func markingRestored(
        at revision: Int,
        originalTasks: [ActionPlanTask]
    ) throws -> ActionPlanReview {
        try ActionPlanReview(
            id: id,
            reviewedAt: reviewedAt,
            sourceLedgerRevision: sourceLedgerRevision,
            taskStatuses: taskStatuses,
            currentCategories: currentCategories,
            changes: changes,
            gaps: gaps,
            originalTasks: originalTasks,
            restoredAtLedgerRevision: revision
        )
    }

    fileprivate func validate(against originalTasks: [ActionPlanTask]) throws {
        let taskByID = Dictionary(uniqueKeysWithValues: originalTasks.map { ($0.id, $0) })
        guard taskStatuses.count == originalTasks.count,
              taskStatuses.allSatisfy({ taskByID[$0.taskID] != nil }) else {
            throw ActionPlanError.invalidReview
        }

        let originalByCategory = Dictionary(
            uniqueKeysWithValues: originalTasks.map {
                ($0.categorySnapshot.category, $0.categorySnapshot)
            }
        )
        let currentByCategory = Dictionary(
            uniqueKeysWithValues: currentCategories.map { ($0.category, $0) }
        )
        let hasCompatibilityGap = gaps.contains(.reportingCurrencyChanged)
            || gaps.contains(.allocationPolicyChanged)
        if hasCompatibilityGap {
            guard currentCategories.isEmpty, changes.isEmpty else {
                throw ActionPlanError.invalidReview
            }
            return
        }
        let isMissingCategory = currentCategories.count < originalTasks.count
        guard gaps.contains(.categoryUnavailable) == isMissingCategory else {
            throw ActionPlanError.invalidReview
        }
        guard changes.count == currentCategories.count,
              changes.allSatisfy({ currentByCategory[$0.category] != nil }) else {
            throw ActionPlanError.invalidReview
        }

        for change in changes {
            guard let original = originalByCategory[change.category],
                  let current = currentByCategory[change.category],
                  change.valueChange == (try? current.currentValue.subtracting(original.currentValue)),
                  change.weightChange == current.currentWeight - original.currentWeight,
                  change.returnedToRange == (current.status == .withinRange) else {
                throw ActionPlanError.invalidReview
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case reviewedAt
        case sourceLedgerRevision
        case restoredAtLedgerRevision
        case taskStatuses
        case currentCategories
        case changes
        case gaps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            reviewedAt: container.decode(Date.self, forKey: .reviewedAt),
            sourceLedgerRevision: container.decode(Int.self, forKey: .sourceLedgerRevision),
            taskStatuses: container.decode(
                [ActionPlanTaskStatusFact].self,
                forKey: .taskStatuses
            ),
            currentCategories: container.decode(
                [ActionPlanCategorySnapshot].self,
                forKey: .currentCategories
            ),
            changes: container.decode([ActionPlanCategoryChange].self, forKey: .changes),
            gaps: container.decode([ActionPlanReviewGap].self, forKey: .gaps),
            restoredAtLedgerRevision: container.decodeIfPresent(
                Int.self,
                forKey: .restoredAtLedgerRevision
            )
        )
    }

    private static func isCanonicalUnique<Value>(
        _ values: [Value],
        key: (Value) -> String
    ) -> Bool {
        let keys = values.map(key)
        return keys == keys.sorted() && Set(keys).count == keys.count
    }
}

public struct ActionPlan: Identifiable, Codable, Equatable, Sendable {
    public static let formatVersion = 1
    public static let maximumTaskCount = AssetCategory.allCases.count
    public static let maximumReviewCount = 24

    public let formatVersion: Int
    public let id: UUID
    public let title: String
    public let createdAt: Date
    public let targetDate: FinancialDate
    public let reviewDate: FinancialDate
    public let sourceLedgerRevision: Int
    public let restoredAtLedgerRevision: Int?
    public let reportingCurrency: Currency
    public let formulaVersion: String
    public let allocationPolicyID: UUID
    public let proposalFingerprint: String
    public let dataQuality: ActionPlanDataQualitySummary
    public let dataGaps: [ActionPlanDataGap]
    public let tasks: [ActionPlanTask]
    public let reviews: [ActionPlanReview]
    public let archivedAt: Date?

    public var isComplete: Bool {
        tasks.allSatisfy { $0.status == .completed || $0.status == .skipped }
    }

    public func updatingTaskStatus(
        taskID: UUID,
        status: ActionPlanTaskStatus,
        at changedAt: Date
    ) throws -> ActionPlan {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw ActionPlanError.invalidPlan
        }
        var nextTasks = tasks
        nextTasks[index] = try nextTasks[index].updatingStatus(status, at: changedAt)
        return try replacing(tasks: nextTasks)
    }

    public func appendingReview(_ review: ActionPlanReview) throws -> ActionPlan {
        var nextReviews = reviews
        if nextReviews.count == Self.maximumReviewCount {
            nextReviews.removeFirst()
        }
        nextReviews.append(review)
        return try replacing(reviews: nextReviews)
    }

    public func archiving(at archivedAt: Date) throws -> ActionPlan {
        try replacing(archivedAt: archivedAt)
    }

    public func markingRestored(at revision: Int) throws -> ActionPlan {
        guard revision >= 0 else { throw ActionPlanError.invalidPlan }
        let restoredReviews = try reviews.map {
            try $0.markingRestored(at: revision, originalTasks: tasks)
        }
        return try ActionPlan(
            id: id,
            title: title,
            createdAt: createdAt,
            targetDate: targetDate,
            reviewDate: reviewDate,
            sourceLedgerRevision: sourceLedgerRevision,
            reportingCurrency: reportingCurrency,
            formulaVersion: formulaVersion,
            allocationPolicyID: allocationPolicyID,
            proposalFingerprint: proposalFingerprint,
            dataQuality: dataQuality,
            dataGaps: dataGaps,
            tasks: tasks,
            reviews: restoredReviews,
            archivedAt: archivedAt,
            restoredAtLedgerRevision: revision
        )
    }

    public init(
        id: UUID,
        title: String,
        createdAt: Date,
        targetDate: FinancialDate,
        reviewDate: FinancialDate,
        sourceLedgerRevision: Int,
        reportingCurrency: Currency,
        formulaVersion: String,
        allocationPolicyID: UUID,
        proposalFingerprint: String,
        dataQuality: ActionPlanDataQualitySummary,
        dataGaps: [ActionPlanDataGap],
        tasks: [ActionPlanTask],
        reviews: [ActionPlanReview],
        archivedAt: Date?,
        restoredAtLedgerRevision: Int? = nil
    ) throws {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let createdComponents = BusinessDateValidator.supportedComponents(
            for: createdAt,
            calendar: BusinessDateValidator.utcGregorianCalendar()
        ) else {
            throw ActionPlanError.invalidPlan
        }
        let createdDateKey = createdComponents.year * 10_000
            + createdComponents.month * 100
            + createdComponents.day
        guard createdDateKey <= Self.dateKey(reviewDate),
              createdDateKey <= Self.dateKey(targetDate),
              Self.dateKey(reviewDate) <= Self.dateKey(targetDate) else {
            throw ActionPlanError.invalidDateOrder
        }
        guard !normalizedTitle.isEmpty,
              normalizedTitle.utf8.count <= 512,
              Self.validBoundedText(formulaVersion),
              Self.validBoundedText(proposalFingerprint),
              restoredAtLedgerRevision.map({ $0 >= 0 }) ?? true,
              BusinessDateValidator.isSupportedUTCInstant(createdAt),
              sourceLedgerRevision >= 0,
              dataGaps.contains(.executionEvidenceMissing),
              (1...Self.maximumTaskCount).contains(tasks.count),
              Self.canonicalTasks(tasks),
              tasks.allSatisfy({
                  $0.statusUpdatedAt >= createdAt &&
                  $0.targetDate == targetDate &&
                  $0.reviewDate == reviewDate &&
                  $0.categorySnapshot.currentValue.currency == reportingCurrency
              }),
              reviews.count <= Self.maximumReviewCount,
              Self.canonicalReviews(reviews),
              Self.canonicalUnique(dataGaps, key: { $0.rawValue }) else {
            throw ActionPlanError.invalidPlan
        }
        if let archivedAt {
            guard BusinessDateValidator.isSupportedUTCInstant(archivedAt), archivedAt >= createdAt else {
                throw ActionPlanError.invalidPlan
            }
        }
        for review in reviews {
            let revisionIsValid: Bool
            if let restoredAtLedgerRevision {
                revisionIsValid = review.restoredAtLedgerRevision == restoredAtLedgerRevision
                    || (review.restoredAtLedgerRevision == nil
                        && review.sourceLedgerRevision >= restoredAtLedgerRevision)
            } else {
                revisionIsValid = review.restoredAtLedgerRevision == nil
                    && review.sourceLedgerRevision >= sourceLedgerRevision
            }
            guard review.reviewedAt >= createdAt,
                  revisionIsValid else {
                throw ActionPlanError.invalidReview
            }
            try review.validate(against: tasks)
        }
        guard proposalFingerprint == (try? ActionPlanFingerprint.make(
            revision: sourceLedgerRevision,
            currency: reportingCurrency,
            policyID: allocationPolicyID,
            formulaVersion: formulaVersion,
            tasks: tasks.map { ($0.categorySnapshot, $0.priority) }
        )) else {
            throw ActionPlanError.invalidPlan
        }

        formatVersion = Self.formatVersion
        self.id = id
        self.title = normalizedTitle
        self.createdAt = createdAt
        self.targetDate = targetDate
        self.reviewDate = reviewDate
        self.sourceLedgerRevision = sourceLedgerRevision
        self.restoredAtLedgerRevision = restoredAtLedgerRevision
        self.reportingCurrency = reportingCurrency
        self.formulaVersion = formulaVersion
        self.allocationPolicyID = allocationPolicyID
        self.proposalFingerprint = proposalFingerprint
        self.dataQuality = dataQuality
        self.dataGaps = dataGaps
        self.tasks = tasks
        self.reviews = reviews
        self.archivedAt = archivedAt
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion
        case id, title, createdAt, targetDate, reviewDate, sourceLedgerRevision
        case restoredAtLedgerRevision
        case reportingCurrency, formulaVersion, allocationPolicyID, proposalFingerprint
        case dataQuality, dataGaps, tasks, reviews, archivedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(Int.self, forKey: .formatVersion) == Self.formatVersion else {
            throw ActionPlanError.invalidPlan
        }
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            title: container.decode(String.self, forKey: .title),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            targetDate: container.decode(FinancialDate.self, forKey: .targetDate),
            reviewDate: container.decode(FinancialDate.self, forKey: .reviewDate),
            sourceLedgerRevision: container.decode(Int.self, forKey: .sourceLedgerRevision),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            formulaVersion: container.decode(String.self, forKey: .formulaVersion),
            allocationPolicyID: container.decode(UUID.self, forKey: .allocationPolicyID),
            proposalFingerprint: container.decode(String.self, forKey: .proposalFingerprint),
            dataQuality: container.decode(ActionPlanDataQualitySummary.self, forKey: .dataQuality),
            dataGaps: container.decode([ActionPlanDataGap].self, forKey: .dataGaps),
            tasks: container.decode([ActionPlanTask].self, forKey: .tasks),
            reviews: container.decode([ActionPlanReview].self, forKey: .reviews),
            archivedAt: container.decodeIfPresent(Date.self, forKey: .archivedAt),
            restoredAtLedgerRevision: container.decodeIfPresent(
                Int.self,
                forKey: .restoredAtLedgerRevision
            )
        )
    }

    private static func validBoundedText(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 512
    }

    private func replacing(
        tasks: [ActionPlanTask]? = nil,
        reviews: [ActionPlanReview]? = nil,
        archivedAt: Date? = nil
    ) throws -> ActionPlan {
        try ActionPlan(
            id: id,
            title: title,
            createdAt: createdAt,
            targetDate: targetDate,
            reviewDate: reviewDate,
            sourceLedgerRevision: sourceLedgerRevision,
            reportingCurrency: reportingCurrency,
            formulaVersion: formulaVersion,
            allocationPolicyID: allocationPolicyID,
            proposalFingerprint: proposalFingerprint,
            dataQuality: dataQuality,
            dataGaps: dataGaps,
            tasks: tasks ?? self.tasks,
            reviews: reviews ?? self.reviews,
            archivedAt: archivedAt ?? self.archivedAt,
            restoredAtLedgerRevision: restoredAtLedgerRevision
        )
    }

    private static func dateKey(_ date: FinancialDate) -> Int {
        (date.year * 10_000) + (date.month * 100) + date.day
    }

    private static func canonicalTasks(_ tasks: [ActionPlanTask]) -> Bool {
        let sorted = tasks.sorted {
            let lhsRank = priorityRank($0.priority)
            let rhsRank = priorityRank($1.priority)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if $0.categorySnapshot.category != $1.categorySnapshot.category {
                return $0.categorySnapshot.category.rawValue < $1.categorySnapshot.category.rawValue
            }
            return $0.id.uuidString < $1.id.uuidString
        }
        return tasks == sorted && Set(tasks.map(\.id)).count == tasks.count &&
            Set(tasks.map { $0.categorySnapshot.category }).count == tasks.count
    }

    private static func priorityRank(_ priority: ActionPlanPriority) -> Int {
        switch priority {
        case .critical: 0
        case .high: 1
        case .medium: 2
        case .low: 3
        }
    }

    private static func canonicalReviews(_ reviews: [ActionPlanReview]) -> Bool {
        let sorted = reviews.sorted {
            if $0.reviewedAt != $1.reviewedAt { return $0.reviewedAt < $1.reviewedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        return reviews == sorted && Set(reviews.map(\.id)).count == reviews.count
    }

    private static func canonicalUnique<Value>(
        _ values: [Value],
        key: (Value) -> String
    ) -> Bool {
        let keys = values.map(key)
        return keys == keys.sorted() && Set(keys).count == keys.count
    }
}

public struct ActionPlanHistory: Codable, Equatable, Sendable {
    public static let maximumPlanCount = 100
    public static let empty = try! ActionPlanHistory(plans: [])

    public let plans: [ActionPlan]

    public init(plans: [ActionPlan]) throws {
        try self.init(validatingPlans: Self.sorted(plans), requireCanonical: true)
    }

    private init(validatingPlans plans: [ActionPlan], requireCanonical: Bool) throws {
        guard plans.count <= Self.maximumPlanCount,
              (!requireCanonical || Self.isCanonical(plans)),
              Set(plans.map(\.id)).count == plans.count else {
            throw ActionPlanError.invalidHistory
        }
        let fingerprints = plans.map(\.proposalFingerprint)
        guard Set(fingerprints).count == fingerprints.count else {
            throw ActionPlanError.duplicateProposalFingerprint
        }
        self.plans = plans
    }

    public func appending(_ plan: ActionPlan) throws -> ActionPlanHistory {
        guard !plans.contains(where: { $0.id == plan.id }) else {
            throw ActionPlanError.invalidHistory
        }
        guard !plans.contains(where: { $0.proposalFingerprint == plan.proposalFingerprint }) else {
            throw ActionPlanError.duplicateProposalFingerprint
        }
        var next = plans + [plan]
        if next.count > Self.maximumPlanCount {
            guard let eviction = next.enumerated()
                .filter({ $0.element.archivedAt != nil })
                .min(by: { lhs, rhs in
                    if lhs.element.createdAt != rhs.element.createdAt {
                        return lhs.element.createdAt < rhs.element.createdAt
                    }
                    return lhs.element.id.uuidString < rhs.element.id.uuidString
                })?.offset else {
                throw ActionPlanError.historyFull
            }
            next.remove(at: eviction)
        }
        return try ActionPlanHistory(plans: Self.sorted(next))
    }

    public func replacing(_ plan: ActionPlan) throws -> ActionPlanHistory {
        guard let index = plans.firstIndex(where: { $0.id == plan.id }) else {
            throw ActionPlanError.invalidHistory
        }
        var next = plans
        next[index] = plan
        return try ActionPlanHistory(plans: Self.sorted(next))
    }

    public func markingRestored(at revision: Int) throws -> ActionPlanHistory {
        try ActionPlanHistory(plans: plans.map {
            try $0.markingRestored(at: revision)
        })
    }

    private enum CodingKeys: String, CodingKey {
        case plans
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            validatingPlans: container.decodeIfPresent([ActionPlan].self, forKey: .plans) ?? [],
            requireCanonical: true
        )
    }

    private static func sorted(_ plans: [ActionPlan]) -> [ActionPlan] {
        plans.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private static func isCanonical(_ plans: [ActionPlan]) -> Bool {
        plans == sorted(plans)
    }
}

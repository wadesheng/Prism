import Foundation

public enum CategoryAllocationRangeError: Error, Equatable, Sendable {
    case invalidWeight
    case invalidOrder
}

public struct CategoryAllocationRange: Codable, Equatable, Hashable, Sendable {
    public let category: AssetCategory
    public let minimumWeight: Decimal
    public let targetWeight: Decimal
    public let maximumWeight: Decimal

    public init(
        category: AssetCategory,
        minimumWeight: Decimal,
        targetWeight: Decimal,
        maximumWeight: Decimal
    ) throws {
        guard !minimumWeight.isNaN,
              !targetWeight.isNaN,
              !maximumWeight.isNaN,
              minimumWeight >= .zero,
              maximumWeight <= Decimal(1) else {
            throw CategoryAllocationRangeError.invalidWeight
        }
        guard minimumWeight <= targetWeight, targetWeight <= maximumWeight else {
            throw CategoryAllocationRangeError.invalidOrder
        }
        self.category = category
        self.minimumWeight = minimumWeight
        self.targetWeight = targetWeight
        self.maximumWeight = maximumWeight
    }

    fileprivate static func zero(for category: AssetCategory) -> Self {
        Self(
            validatedCategory: category,
            minimumWeight: .zero,
            targetWeight: .zero,
            maximumWeight: .zero
        )
    }

    private init(
        validatedCategory category: AssetCategory,
        minimumWeight: Decimal,
        targetWeight: Decimal,
        maximumWeight: Decimal
    ) {
        self.category = category
        self.minimumWeight = minimumWeight
        self.targetWeight = targetWeight
        self.maximumWeight = maximumWeight
    }

    private enum CodingKeys: String, CodingKey {
        case category
        case minimumWeight
        case targetWeight
        case maximumWeight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            category: container.decode(AssetCategory.self, forKey: .category),
            minimumWeight: container.decode(Decimal.self, forKey: .minimumWeight),
            targetWeight: container.decode(Decimal.self, forKey: .targetWeight),
            maximumWeight: container.decode(Decimal.self, forKey: .maximumWeight)
        )
    }
}

public enum AllocationPolicyError: Error, Equatable, Sendable {
    case invalidEffectiveAt
    case emptyRanges
    case tooManyRanges(maximum: Int, actual: Int)
    case duplicateCategory(AssetCategory)
    case invalidMinimumTotal
    case invalidTargetTotal
    case invalidMaximumTotal
    case riskProfileNotEffective
    case calculationFailed
}

public struct AllocationPolicy: Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let effectiveAt: Date
    public let ranges: [CategoryAllocationRange]
    public let basedOnRiskProfileVersion: RiskProfileVersion?

    public init(
        id: UUID = UUID(),
        effectiveAt: Date,
        ranges: [CategoryAllocationRange],
        basedOnRiskProfileVersion: RiskProfileVersion? = nil
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(effectiveAt) else {
            throw AllocationPolicyError.invalidEffectiveAt
        }
        if let basedOnRiskProfileVersion,
           basedOnRiskProfileVersion.effectiveAt > effectiveAt {
            throw AllocationPolicyError.riskProfileNotEffective
        }
        guard !ranges.isEmpty else {
            throw AllocationPolicyError.emptyRanges
        }
        guard ranges.count <= AssetCategory.allCases.count else {
            throw AllocationPolicyError.tooManyRanges(
                maximum: AssetCategory.allCases.count,
                actual: ranges.count
            )
        }

        var rangesByCategory: [AssetCategory: CategoryAllocationRange] = [:]
        for range in ranges {
            guard rangesByCategory.updateValue(range, forKey: range.category) == nil else {
                throw AllocationPolicyError.duplicateCategory(range.category)
            }
        }
        let canonical = AssetCategory.allCases
            .sorted { $0.rawValue < $1.rawValue }
            .map { rangesByCategory[$0] ?? .zero(for: $0) }

        guard let minimumTotal = allocationSum(canonical.map(\.minimumWeight)),
              let targetTotal = allocationSum(canonical.map(\.targetWeight)),
              let maximumTotal = allocationSum(canonical.map(\.maximumWeight)) else {
            throw AllocationPolicyError.calculationFailed
        }
        guard minimumTotal <= Decimal(1) else {
            throw AllocationPolicyError.invalidMinimumTotal
        }
        guard targetTotal == Decimal(1) else {
            throw AllocationPolicyError.invalidTargetTotal
        }
        guard maximumTotal >= Decimal(1) else {
            throw AllocationPolicyError.invalidMaximumTotal
        }

        self.id = id
        self.effectiveAt = effectiveAt
        self.ranges = canonical
        self.basedOnRiskProfileVersion = basedOnRiskProfileVersion
    }

    public func range(for category: AssetCategory) -> CategoryAllocationRange {
        ranges.first(where: { $0.category == category }) ?? .zero(for: category)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case effectiveAt
        case ranges
        case basedOnRiskProfileVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rangesDecoder = try container.superDecoder(forKey: .ranges)
        var rangesContainer = try rangesDecoder.unkeyedContainer()
        if let count = rangesContainer.count,
           count > AssetCategory.allCases.count {
            throw DecodingError.dataCorruptedError(
                forKey: .ranges,
                in: container,
                debugDescription: "Allocation ranges exceed the category limit."
            )
        }
        var ranges: [CategoryAllocationRange] = []
        while !rangesContainer.isAtEnd,
              ranges.count <= AssetCategory.allCases.count {
            ranges.append(try rangesContainer.decode(CategoryAllocationRange.self))
        }
        guard rangesContainer.isAtEnd,
              ranges.count <= AssetCategory.allCases.count else {
            throw DecodingError.dataCorruptedError(
                forKey: .ranges,
                in: container,
                debugDescription: "Allocation ranges exceed the category limit."
            )
        }
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            effectiveAt: container.decode(Date.self, forKey: .effectiveAt),
            ranges: ranges,
            basedOnRiskProfileVersion: container.decodeIfPresent(
                RiskProfileVersion.self,
                forKey: .basedOnRiskProfileVersion
            )
        )
    }
}

private func allocationSum(_ values: [Decimal]) -> Decimal? {
    var result = Decimal.zero
    for value in values {
        var lhs = result
        var rhs = value
        var next = Decimal()
        let error = NSDecimalAdd(&next, &lhs, &rhs, .bankers)
        guard error == .noError || error == .lossOfPrecision, !next.isNaN else {
            return nil
        }
        result = next
    }
    return result
}

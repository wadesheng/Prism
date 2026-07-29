import Foundation

public enum MonthEndBaselineError:
    Error,
    Equatable,
    Sendable
{
    case invalidCutoff
    case invalidCreatedAt
    case invalidRevision
    case invalidVersion
    case invalidFact(UUID)
    case invalidCoverage
    case duplicateBaseline(UUID)
    case invalidCorrection(UUID)
    case historyLimitExceeded
}

public enum MonthEndObjectStatus:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case due
    case reconciled
    case confirmed
    case partial
    case notDue
    case overdue
    case missing
}

public enum MonthEndBaselineStatus:
    String,
    Codable,
    Hashable,
    Sendable
{
    case complete
    case incomplete
}

public struct MonthEndAccountOwnership:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let accountID: UUID?
    public let accountName: String?
    public let institutionID: UUID?
    public let institutionName: String?
}

public struct MonthEndAssetFact:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public var id: UUID { asset.id }
    public let asset: Asset
    public let ownership: MonthEndAccountOwnership
    public let valuation: Valuation?
    public let evidenceDate: FinancialDate?
    public let reviewCadence: ReviewCadence
    public let status: MonthEndObjectStatus
    public let reviewConfirmation:
        FinancialReviewFactConfirmation?
    public let convertedValue: Money?
}

public struct MonthEndLiabilityFact:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public var id: UUID { liability.id }
    public let liability: Liability
    public let observation: LiabilityBalanceObservation?
    public let evidenceDate: FinancialDate?
    public let reviewCadence: ReviewCadence
    public let status: MonthEndObjectStatus
    public let reviewConfirmation:
        FinancialReviewFactConfirmation?
    public let convertedValue: Money?
}

public struct MonthEndCoverage:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let objectCount: Int
    public let convertedObjectCount: Int
    public let convertedAssetValue: Money
    public let convertedLiabilityValue: Money
    public let netWorth: Money
    public let coverageRatio: Decimal
    public let unconvertedValues: [Money]

    public init(
        objectCount: Int,
        convertedObjectCount: Int,
        convertedAssetValue: Money,
        convertedLiabilityValue: Money,
        unconvertedValues: [Money]
    ) throws {
        guard objectCount >= 0,
              (0...objectCount).contains(
                  convertedObjectCount
              ),
              convertedAssetValue.currency
                == convertedLiabilityValue.currency,
              convertedAssetValue.amount >= .zero,
              convertedLiabilityValue.amount >= .zero,
              unconvertedValues.allSatisfy({
                  $0.amount >= .zero
              }) else {
            throw MonthEndBaselineError.invalidCoverage
        }
        let ratio = objectCount == 0
            ? Decimal(1)
            : Decimal(convertedObjectCount)
                / Decimal(objectCount)
        guard !ratio.isNaN,
              let netWorth = try? convertedAssetValue
                .subtracting(convertedLiabilityValue) else {
            throw MonthEndBaselineError.invalidCoverage
        }
        self.objectCount = objectCount
        self.convertedObjectCount = convertedObjectCount
        self.convertedAssetValue = convertedAssetValue
        self.convertedLiabilityValue =
            convertedLiabilityValue
        self.netWorth = netWorth
        coverageRatio = ratio
        self.unconvertedValues = unconvertedValues.sorted {
            if $0.currency != $1.currency {
                return $0.currency.rawValue
                    < $1.currency.rawValue
            }
            return $0.amount < $1.amount
        }
    }
}

public struct MonthEndFinancialBaseline:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public static let schemaVersion = 1
    public static let formulaVersion =
        "month-end-financial-baseline-v1"

    public let id: UUID
    public let cutoff: FinancialDate
    public let reportingCurrency: Currency
    public let sourceLedgerRevision: Int
    public let schemaVersion: Int
    public let formulaVersion: String
    public let version: Int
    public let createdAt: Date
    public let correctsBaselineID: UUID?
    public let assets: [MonthEndAssetFact]
    public let liabilities: [MonthEndLiabilityFact]
    public let exchangeRates: [ExchangeRate]
    public let coverage: MonthEndCoverage
    public let status: MonthEndBaselineStatus

    public init(
        id: UUID = UUID(),
        cutoff: FinancialDate,
        reportingCurrency: Currency,
        sourceLedgerRevision: Int,
        version: Int,
        createdAt: Date,
        correctsBaselineID: UUID? = nil,
        assets: [MonthEndAssetFact],
        liabilities: [MonthEndLiabilityFact],
        exchangeRates: [ExchangeRate],
        coverage: MonthEndCoverage
    ) throws {
        guard Self.isMonthEnd(cutoff) else {
            throw MonthEndBaselineError.invalidCutoff
        }
        guard sourceLedgerRevision >= 0 else {
            throw MonthEndBaselineError.invalidRevision
        }
        guard version > 0,
              correctsBaselineID != id else {
            throw MonthEndBaselineError.invalidVersion
        }
        let milliseconds = (
            createdAt.timeIntervalSince1970 * 1_000
        ).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(
                  exactly: milliseconds
              ) else {
            throw MonthEndBaselineError.invalidCreatedAt
        }
        guard Set(assets.map(\.id)).count == assets.count,
              Set(liabilities.map(\.id)).count
                == liabilities.count,
              assets == assets.sorted(by: {
                  $0.id.uuidString < $1.id.uuidString
              }),
              liabilities == liabilities.sorted(by: {
                  $0.id.uuidString < $1.id.uuidString
              }),
              coverage.objectCount
                == assets.count + liabilities.count,
              coverage.convertedObjectCount
                == assets.count(where: {
                    $0.convertedValue != nil
                }) + liabilities.count(where: {
                    $0.convertedValue != nil
                }),
              coverage.convertedAssetValue.currency
                == reportingCurrency,
              coverage.convertedLiabilityValue.currency
                == reportingCurrency,
              assets.allSatisfy({
                  $0.convertedValue?.currency == nil
                    || $0.convertedValue?.currency
                        == reportingCurrency
              }),
              assets.allSatisfy({
                  guard let confirmation =
                          $0.reviewConfirmation else {
                      return $0.status != .confirmed
                  }
                  let subjectMatches =
                      confirmation.subjectKind
                          == .asset
                          && confirmation.subjectID
                              == $0.id
                      || confirmation.subjectKind
                          == .account
                          && confirmation.subjectID
                              == $0.ownership
                                  .accountID
                  return $0.status == .confirmed
                      && subjectMatches
              }),
              liabilities.allSatisfy({
                  $0.convertedValue?.currency == nil
                    || $0.convertedValue?.currency
                        == reportingCurrency
              }),
              liabilities.allSatisfy({
                  guard let confirmation =
                          $0.reviewConfirmation else {
                      return $0.status != .confirmed
                  }
                  return $0.status == .confirmed
                      && confirmation
                          .subjectKind
                          == .liability
                      && confirmation
                          .subjectID == $0.id
              }) else {
            throw MonthEndBaselineError.invalidCoverage
        }
        self.id = id
        self.cutoff = cutoff
        self.reportingCurrency = reportingCurrency
        self.sourceLedgerRevision = sourceLedgerRevision
        schemaVersion = Self.schemaVersion
        formulaVersion = Self.formulaVersion
        self.version = version
        self.createdAt = Date(
            timeIntervalSince1970:
                Double(canonicalMilliseconds) / 1_000
        )
        self.correctsBaselineID = correctsBaselineID
        self.assets = assets
        self.liabilities = liabilities
        self.exchangeRates = exchangeRates
        self.coverage = coverage
        status = Self.isComplete(
            assets: assets,
            liabilities: liabilities,
            coverage: coverage
        ) ? .complete : .incomplete
    }

    private static func isComplete(
        assets: [MonthEndAssetFact],
        liabilities: [MonthEndLiabilityFact],
        coverage: MonthEndCoverage
    ) -> Bool {
        guard coverage.coverageRatio == Decimal(1) else {
            return false
        }
        let statuses =
            assets.map(\.status)
                + liabilities.map(\.status)
        let completeStatuses:
            Set<MonthEndObjectStatus> = [
                .reconciled,
                .confirmed,
                .notDue,
            ]
        return statuses.allSatisfy(
            completeStatuses.contains
        )
    }

    private static func isMonthEnd(
        _ date: FinancialDate
    ) -> Bool {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let instant = calendar.date(
            from: DateComponents(
                year: date.year,
                month: date.month,
                day: date.day
            )
        ),
        let next = calendar.date(
            byAdding: .day,
            value: 1,
            to: instant
        ) else {
            return false
        }
        return calendar.component(.month, from: instant)
            != calendar.component(.month, from: next)
    }

    private enum CodingKeys: String, CodingKey {
        case id, cutoff, reportingCurrency
        case sourceLedgerRevision, schemaVersion
        case formulaVersion, version, createdAt
        case correctsBaselineID, assets, liabilities
        case exchangeRates, coverage, status
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        guard try container.decode(
            Int.self,
            forKey: .schemaVersion
        ) == Self.schemaVersion,
        try container.decode(
            String.self,
            forKey: .formulaVersion
        ) == Self.formulaVersion else {
            throw MonthEndBaselineError.invalidVersion
        }
        let decodedStatus = try container.decode(
            MonthEndBaselineStatus.self,
            forKey: .status
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            cutoff: container.decode(
                FinancialDate.self,
                forKey: .cutoff
            ),
            reportingCurrency: container.decode(
                Currency.self,
                forKey: .reportingCurrency
            ),
            sourceLedgerRevision: container.decode(
                Int.self,
                forKey: .sourceLedgerRevision
            ),
            version: container.decode(
                Int.self,
                forKey: .version
            ),
            createdAt: container.decode(
                Date.self,
                forKey: .createdAt
            ),
            correctsBaselineID: container.decodeIfPresent(
                UUID.self,
                forKey: .correctsBaselineID
            ),
            assets: prismDecodeBoundedArray(
                MonthEndAssetFact.self,
                from: container,
                forKey: .assets,
                maximumCount:
                    PortfolioAnalysisInput.maximumAssetCount,
                description:
                    "Month-end asset facts exceed their limit."
            ),
            liabilities: prismDecodeBoundedArray(
                MonthEndLiabilityFact.self,
                from: container,
                forKey: .liabilities,
                maximumCount:
                    PortfolioAnalysisInput.maximumLiabilityCount,
                description:
                    "Month-end liability facts exceed their limit."
            ),
            exchangeRates: prismDecodeBoundedArray(
                ExchangeRate.self,
                from: container,
                forKey: .exchangeRates,
                maximumCount:
                    PortfolioAnalysisInput.maximumExchangeRateCount,
                description:
                    "Month-end exchange rates exceed their limit."
            ),
            coverage: container.decode(
                MonthEndCoverage.self,
                forKey: .coverage
            )
        )
        guard status == decodedStatus else {
            throw MonthEndBaselineError.invalidCoverage
        }
    }
}

public struct MonthEndBaselineHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumBaselineCount = 480
    public static let empty =
        try! MonthEndBaselineHistory()

    public let baselines: [MonthEndFinancialBaseline]

    public init(
        baselines: [MonthEndFinancialBaseline] = []
    ) throws {
        guard baselines.count <= Self.maximumBaselineCount else {
            throw MonthEndBaselineError.historyLimitExceeded
        }
        guard Set(baselines.map(\.id)).count
                == baselines.count else {
            throw MonthEndBaselineError.duplicateBaseline(
                baselines.first!.id
            )
        }
        let byID = Dictionary(
            uniqueKeysWithValues:
                baselines.map { ($0.id, $0) }
        )
        var corrected: Set<UUID> = []
        for baseline in baselines {
            if let originalID =
                baseline.correctsBaselineID {
                guard let original = byID[originalID],
                      original.cutoff == baseline.cutoff,
                      original.reportingCurrency
                        == baseline.reportingCurrency,
                      original.formulaVersion
                        == baseline.formulaVersion,
                      original.version + 1 == baseline.version,
                      original.createdAt < baseline.createdAt,
                      corrected.insert(originalID).inserted else {
                    throw MonthEndBaselineError
                        .invalidCorrection(baseline.id)
                }
            } else {
                guard baseline.version == 1 else {
                    throw MonthEndBaselineError
                        .invalidVersion
                }
            }
        }
        self.baselines = baselines.sorted {
            if $0.cutoff != $1.cutoff {
                return monthEndDateKey($0.cutoff)
                    < monthEndDateKey($1.cutoff)
            }
            return $0.version < $1.version
        }
    }

    public func isSuperseded(
        _ baselineID: UUID
    ) -> Bool {
        baselines.contains {
            $0.correctsBaselineID == baselineID
        }
    }

    public func effective(
        cutoff: FinancialDate,
        reportingCurrency: Currency
    ) -> MonthEndFinancialBaseline? {
        baselines.last {
            $0.cutoff == cutoff
                && $0.reportingCurrency
                    == reportingCurrency
                && !isSuperseded($0.id)
        }
    }

    public func appending(
        _ baseline: MonthEndFinancialBaseline
    ) throws -> Self {
        try Self(baselines: baselines + [baseline])
    }

    private enum CodingKeys: String, CodingKey {
        case baselines
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            baselines: prismDecodeBoundedArray(
                MonthEndFinancialBaseline.self,
                from: container,
                forKey: .baselines,
                maximumCount: Self.maximumBaselineCount,
                description:
                    "Month-end baseline history exceeds its limit."
            )
        )
    }
}

private func monthEndDateKey(
    _ date: FinancialDate
) -> Int {
    date.year * 10_000 + date.month * 100 + date.day
}

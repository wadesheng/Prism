import Foundation

public enum CashSafetyForecastError:
    Error,
    Equatable,
    Sendable
{
    case invalidRevision
    case invalidAnalysisDate
    case invalidCreatedAt
    case invalidFormula
    case invalidPoint
    case invalidSummary
    case duplicateForecast(UUID)
    case historyLimitExceeded
}

public enum CashSafetyForecastGap:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    case missingMonthEndBaseline
    case incompleteMonthEndBaseline(UUID)
    case staleMonthEndBaseline(UUID)
    case missingCashValuation(UUID)
    case staleCashEvidence(UUID)
    case missingExchangeRate(
        assetID: UUID,
        currency: Currency
    )
    case missingEventExchangeRate(
        eventVersionID: UUID,
        currency: Currency
    )
}

public struct CashSafetyPoint:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let date: FinancialDate
    public let lowerBalance: Money
    public let upperBalance: Money

    public init(
        date: FinancialDate,
        lowerBalance: Money,
        upperBalance: Money
    ) throws {
        guard lowerBalance.currency
                == upperBalance.currency,
              lowerBalance.amount
                <= upperBalance.amount else {
            throw CashSafetyForecastError.invalidPoint
        }
        self.date = date
        self.lowerBalance = lowerBalance
        self.upperBalance = upperBalance
    }
}

public struct AccountCashSafetyForecast:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public var id: UUID { accountID }
    public let accountID: UUID
    public let points: [CashSafetyPoint]
    public let minimumLowerBalance: Money
    public let minimumUpperBalance: Money
    public let minimumBalanceDate: FinancialDate
    public let earliestShortfallDate: FinancialDate?
    public let isComplete: Bool

    public init(
        accountID: UUID,
        points: [CashSafetyPoint],
        isComplete: Bool
    ) throws {
        guard let first = points.first,
              !points.isEmpty,
              points.allSatisfy({
                  $0.lowerBalance.currency
                    == first.lowerBalance.currency
              }) else {
            throw CashSafetyForecastError.invalidPoint
        }
        let minimum = points.min {
            if $0.lowerBalance.amount
                != $1.lowerBalance.amount {
                return $0.lowerBalance.amount
                    < $1.lowerBalance.amount
            }
            return cashSafetyDateKey($0.date)
                < cashSafetyDateKey($1.date)
        }!
        self.accountID = accountID
        self.points = points
        minimumLowerBalance = minimum.lowerBalance
        minimumUpperBalance = minimum.upperBalance
        minimumBalanceDate = minimum.date
        earliestShortfallDate = points.first {
            $0.lowerBalance.amount < .zero
        }?.date
        self.isComplete = isComplete
    }

    private enum CodingKeys: String, CodingKey {
        case accountID, points
        case minimumLowerBalance
        case minimumUpperBalance
        case minimumBalanceDate
        case earliestShortfallDate
        case isComplete
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        let lower = try container.decode(
            Money.self,
            forKey: .minimumLowerBalance
        )
        let upper = try container.decode(
            Money.self,
            forKey: .minimumUpperBalance
        )
        let date = try container.decode(
            FinancialDate.self,
            forKey: .minimumBalanceDate
        )
        let shortfall = try container.decodeIfPresent(
            FinancialDate.self,
            forKey: .earliestShortfallDate
        )
        try self.init(
            accountID: container.decode(
                UUID.self,
                forKey: .accountID
            ),
            points: prismDecodeBoundedArray(
                CashSafetyPoint.self,
                from: container,
                forKey: .points,
                maximumCount:
                    CashSafetyForecast.maximumPointCount,
                description:
                    "Account cash forecast points exceed their limit."
            ),
            isComplete: container.decode(
                Bool.self,
                forKey: .isComplete
            )
        )
        guard minimumLowerBalance == lower,
              minimumUpperBalance == upper,
              minimumBalanceDate == date,
              earliestShortfallDate == shortfall else {
            throw CashSafetyForecastError.invalidSummary
        }
    }
}

public struct CashSafetyForecast:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public static let horizonDays = 90
    public static let formulaVersion =
        "cash-safety-explicit-events-v1"
    public static let maximumPointCount = 1_002
    public static let maximumEventVersionCount = 1_000
    public static let maximumOccurrenceCount = 20_000

    public let id: UUID
    public let baselineID: UUID?
    public let sourceLedgerRevision: Int
    public let analysisDate: FinancialDate
    public let reportingCurrency: Currency
    public let formulaVersion: String
    public let createdAt: Date
    public let eventVersionIDs: [UUID]
    public let occurrenceIDs: [UUID]
    public let points: [CashSafetyPoint]
    public let accountForecasts:
        [AccountCashSafetyForecast]
    public let unassignedOccurrenceCount: Int
    public let unassignedNetLowerAmount: Money
    public let unassignedNetUpperAmount: Money
    public let minimumLowerBalance: Money
    public let minimumUpperBalance: Money
    public let minimumBalanceDate: FinancialDate
    public let earliestShortfallDate: FinancialDate?
    public let gaps: [CashSafetyForecastGap]

    public init(
        id: UUID = UUID(),
        baselineID: UUID?,
        sourceLedgerRevision: Int,
        analysisDate: FinancialDate,
        reportingCurrency: Currency,
        createdAt: Date,
        eventVersionIDs: [UUID],
        occurrenceIDs: [UUID] = [],
        points: [CashSafetyPoint],
        accountForecasts:
            [AccountCashSafetyForecast] = [],
        unassignedOccurrenceCount: Int = 0,
        unassignedNetLowerAmount: Money? = nil,
        unassignedNetUpperAmount: Money? = nil,
        gaps: [CashSafetyForecastGap]
    ) throws {
        guard sourceLedgerRevision >= 0 else {
            throw CashSafetyForecastError.invalidRevision
        }
        guard analysisDate.utcStartDate
                .addingTimeInterval(
                    -14 * 60 * 60
                ) <= createdAt else {
            throw CashSafetyForecastError
                .invalidAnalysisDate
        }
        let milliseconds = (
            createdAt.timeIntervalSince1970 * 1_000
        ).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(
                  exactly: milliseconds
              ) else {
            throw CashSafetyForecastError.invalidCreatedAt
        }
        let sortedAccountForecasts =
            accountForecasts.sorted {
                $0.accountID.uuidString
                    < $1.accountID.uuidString
            }
        guard !points.isEmpty,
              points.count <= Self.maximumPointCount,
              eventVersionIDs.count
                <= Self.maximumEventVersionCount,
              occurrenceIDs.count
                <= Self.maximumOccurrenceCount,
              Set(eventVersionIDs).count
                == eventVersionIDs.count,
              Set(occurrenceIDs).count
                == occurrenceIDs.count,
              Set(gaps).count == gaps.count,
              Set(accountForecasts.map(\.accountID))
                    .count == accountForecasts.count,
              accountForecasts
                    == sortedAccountForecasts,
              unassignedOccurrenceCount >= 0,
              points.allSatisfy({
                  $0.lowerBalance.currency
                        == reportingCurrency
                    && $0.upperBalance.currency
                        == reportingCurrency
              }),
              points == points.sorted(by: {
                  cashSafetyDateKey($0.date)
                    < cashSafetyDateKey($1.date)
              }),
              Set(points.map(\.date)).count
                == points.count,
              points.first?.date == analysisDate,
              points.last?.date
                == CashSafetyDateMath.addingDays(
                    Self.horizonDays,
                    to: analysisDate
                ) else {
            throw CashSafetyForecastError.invalidPoint
        }
        let minimumPoint = points.min {
            if $0.lowerBalance.amount
                != $1.lowerBalance.amount {
                return $0.lowerBalance.amount
                    < $1.lowerBalance.amount
            }
            return cashSafetyDateKey($0.date)
                < cashSafetyDateKey($1.date)
        }!
        self.id = id
        self.baselineID = baselineID
        self.sourceLedgerRevision = sourceLedgerRevision
        self.analysisDate = analysisDate
        self.reportingCurrency = reportingCurrency
        formulaVersion = Self.formulaVersion
        self.createdAt = Date(
            timeIntervalSince1970:
                Double(canonicalMilliseconds) / 1_000
        )
        self.eventVersionIDs = eventVersionIDs
        self.occurrenceIDs = occurrenceIDs
        self.points = points
        self.accountForecasts = accountForecasts
        self.unassignedOccurrenceCount =
            unassignedOccurrenceCount
        let zero = Money.zero(
            currency: reportingCurrency
        )
        self.unassignedNetLowerAmount =
            unassignedNetLowerAmount ?? zero
        self.unassignedNetUpperAmount =
            unassignedNetUpperAmount ?? zero
        guard self.unassignedNetLowerAmount.currency
                == reportingCurrency,
              self.unassignedNetUpperAmount.currency
                == reportingCurrency,
              self.unassignedNetLowerAmount.amount
                <= self.unassignedNetUpperAmount.amount else {
            throw CashSafetyForecastError.invalidSummary
        }
        minimumLowerBalance =
            minimumPoint.lowerBalance
        minimumUpperBalance =
            minimumPoint.upperBalance
        minimumBalanceDate = minimumPoint.date
        earliestShortfallDate = points.first {
            $0.lowerBalance.amount < .zero
        }?.date
        self.gaps = gaps.sorted {
            cashSafetyGapKey($0)
                < cashSafetyGapKey($1)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, baselineID, sourceLedgerRevision
        case analysisDate, reportingCurrency
        case formulaVersion, createdAt
        case eventVersionIDs, points
        case occurrenceIDs, accountForecasts
        case unassignedOccurrenceCount
        case unassignedNetLowerAmount
        case unassignedNetUpperAmount
        case minimumLowerBalance
        case minimumUpperBalance
        case minimumBalanceDate
        case earliestShortfallDate
        case gaps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        guard try container.decode(
            String.self,
            forKey: .formulaVersion
        ) == Self.formulaVersion else {
            throw CashSafetyForecastError.invalidFormula
        }
        let decodedMinimumLower =
            try container.decode(
                Money.self,
                forKey: .minimumLowerBalance
            )
        let decodedMinimumUpper =
            try container.decode(
                Money.self,
                forKey: .minimumUpperBalance
            )
        let decodedMinimumDate =
            try container.decode(
                FinancialDate.self,
                forKey: .minimumBalanceDate
            )
        let decodedShortfall =
            try container.decodeIfPresent(
                FinancialDate.self,
                forKey: .earliestShortfallDate
            )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            baselineID: container.decodeIfPresent(
                UUID.self,
                forKey: .baselineID
            ),
            sourceLedgerRevision: container.decode(
                Int.self,
                forKey: .sourceLedgerRevision
            ),
            analysisDate: container.decode(
                FinancialDate.self,
                forKey: .analysisDate
            ),
            reportingCurrency: container.decode(
                Currency.self,
                forKey: .reportingCurrency
            ),
            createdAt: container.decode(
                Date.self,
                forKey: .createdAt
            ),
            eventVersionIDs: prismDecodeBoundedArray(
                UUID.self,
                from: container,
                forKey: .eventVersionIDs,
                maximumCount:
                    Self.maximumOccurrenceCount,
                description:
                    "Cash forecast event references exceed their limit."
            ),
            occurrenceIDs: container.contains(
                .occurrenceIDs
            ) ? prismDecodeBoundedArray(
                UUID.self,
                from: container,
                forKey: .occurrenceIDs,
                maximumCount:
                    Self.maximumEventVersionCount,
                description:
                    "Cash forecast occurrence references exceed their limit."
            ) : [],
            points: prismDecodeBoundedArray(
                CashSafetyPoint.self,
                from: container,
                forKey: .points,
                maximumCount:
                    Self.maximumPointCount,
                description:
                    "Cash forecast points exceed their limit."
            ),
            accountForecasts: container.contains(
                .accountForecasts
            ) ? prismDecodeBoundedArray(
                AccountCashSafetyForecast.self,
                from: container,
                forKey: .accountForecasts,
                maximumCount:
                    LedgerSnapshot.maximumAccountCount,
                description:
                    "Account cash forecasts exceed their limit."
            ) : [],
            unassignedOccurrenceCount:
                container.decodeIfPresent(
                    Int.self,
                    forKey:
                        .unassignedOccurrenceCount
                ) ?? 0,
            unassignedNetLowerAmount:
                container.decodeIfPresent(
                    Money.self,
                    forKey:
                        .unassignedNetLowerAmount
                ),
            unassignedNetUpperAmount:
                container.decodeIfPresent(
                    Money.self,
                    forKey:
                        .unassignedNetUpperAmount
                ),
            gaps: prismDecodeBoundedArray(
                CashSafetyForecastGap.self,
                from: container,
                forKey: .gaps,
                maximumCount:
                    PortfolioAnalysisInput.maximumAssetCount
                        + 3,
                description:
                    "Cash forecast gaps exceed their limit."
            )
        )
        guard minimumLowerBalance
                    == decodedMinimumLower,
              minimumUpperBalance
                    == decodedMinimumUpper,
              minimumBalanceDate
                    == decodedMinimumDate,
              earliestShortfallDate
                    == decodedShortfall else {
            throw CashSafetyForecastError.invalidSummary
        }
    }
}

public struct CashSafetyForecastHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumForecastCount = 500
    public static let empty =
        try! CashSafetyForecastHistory()

    public let forecasts: [CashSafetyForecast]

    public init(
        forecasts: [CashSafetyForecast] = []
    ) throws {
        guard forecasts.count
                <= Self.maximumForecastCount else {
            throw CashSafetyForecastError
                .historyLimitExceeded
        }
        guard Set(forecasts.map(\.id)).count
                == forecasts.count else {
            throw CashSafetyForecastError
                .duplicateForecast(forecasts.first!.id)
        }
        self.forecasts = forecasts.sorted {
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString
                < $1.id.uuidString
        }
    }

    public func appending(
        _ forecast: CashSafetyForecast
    ) throws -> Self {
        try Self(forecasts: forecasts + [forecast])
    }

    private enum CodingKeys: String, CodingKey {
        case forecasts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            forecasts: prismDecodeBoundedArray(
                CashSafetyForecast.self,
                from: container,
                forKey: .forecasts,
                maximumCount:
                    Self.maximumForecastCount,
                description:
                    "Cash forecast history exceeds its limit."
            )
        )
    }
}

public enum CashSafetyForecastAvailability:
    Equatable,
    Sendable
{
    case current(CashSafetyForecast)
    case incomplete(CashSafetyForecast)
    case stale
    case missing
}

public struct CashSafetyForecastSelector: Sendable {
    public init() {}

    public func availability(
        in ledger: LedgerSnapshot,
        referenceDate: Date,
        timeZone: TimeZone = .current
    ) -> CashSafetyForecastAvailability {
        guard let analysisDate =
                FinancialDate.businessDate(
                    from: referenceDate,
                    timeZone: timeZone
                ) else {
            return ledger.cashSafetyForecastHistory
                .forecasts.isEmpty
                ? .missing
                : .stale
        }
        return availability(
            in: ledger,
            analysisDate: analysisDate
        )
    }

    public func availability(
        in ledger: LedgerSnapshot,
        analysisDate: FinancialDate
    ) -> CashSafetyForecastAvailability {
        guard !ledger.cashSafetyForecastHistory
                .forecasts.isEmpty else {
            return .missing
        }
        if let forecast = ledger
            .cashSafetyForecastHistory.forecasts
            .reversed().first(where: {
                isCurrent(
                    $0,
                    in: ledger,
                    analysisDate: analysisDate
                )
            }) {
            return forecast.gaps.isEmpty
                ? .current(forecast)
                : .incomplete(forecast)
        }
        return .stale
    }

    public func isCurrent(
        _ forecast: CashSafetyForecast,
        in ledger: LedgerSnapshot,
        analysisDate: FinancialDate
    ) -> Bool {
        guard forecast.analysisDate == analysisDate,
              forecast.reportingCurrency
                == ledger.reportingCurrency,
              sourceRevisionMatches(
                  forecast,
                  ledger: ledger
              ),
              forecast.baselineID
                == latestBaselineID(
                    ledger: ledger,
                    analysisDate: analysisDate,
                    reportingCurrency:
                        ledger.reportingCurrency
                ),
              let horizon =
                CashSafetyDateMath.addingDays(
                    CashSafetyForecast.horizonDays,
                    to: analysisDate
                ) else {
            return false
        }
        let identity = expectedEventIdentity(
            ledger: ledger,
            analysisDate: analysisDate,
            horizon: horizon
        )
        return Set(forecast.eventVersionIDs)
                == identity.eventVersionIDs
            && Set(forecast.occurrenceIDs)
                == identity.occurrenceIDs
    }

    private func sourceRevisionMatches(
        _ forecast: CashSafetyForecast,
        ledger: LedgerSnapshot
    ) -> Bool {
        if forecast.sourceLedgerRevision
            == ledger.revision {
            return true
        }
        let (persistedRevision, overflow) =
            forecast.sourceLedgerRevision
                .addingReportingOverflow(1)
        return !overflow
            && persistedRevision == ledger.revision
            && ledger.cashSafetyForecastHistory
                .forecasts.contains {
                    $0.id == forecast.id
                }
    }

    private func expectedEventIdentity(
        ledger: LedgerSnapshot,
        analysisDate: FinancialDate,
        horizon: FinancialDate
    ) -> (
        eventVersionIDs: Set<UUID>,
        occurrenceIDs: Set<UUID>
    ) {
        let latestVersionIDs = Set(
            ledger.expectedCashEventHistory
                .latest.map(\.id)
        )
        let occurrenceHistory =
            ledger.expectedCashOccurrenceHistory
        if !occurrenceHistory.occurrences.isEmpty {
            let occurrences =
                occurrenceHistory.occurrences.filter {
                    latestVersionIDs.contains(
                        $0.eventVersionID
                    )
                        && occurrenceHistory.status(
                            for: $0,
                            on: analysisDate
                        ) == .futurePending
                        && $0.scheduledDate.isAfter(
                            analysisDate
                        )
                        && !$0.scheduledDate.isAfter(
                            horizon
                        )
                }
            return (
                Set(occurrences.map(\.eventVersionID)),
                Set(occurrences.map(\.id))
            )
        }
        let versions = ledger
            .expectedCashEventHistory.latest.filter {
                $0.occurrenceDate.isAfter(
                    analysisDate
                )
                    && !$0.occurrenceDate.isAfter(
                        horizon
                    )
            }
        return (
            Set(versions.map(\.id)),
            []
        )
    }

    private func latestBaselineID(
        ledger: LedgerSnapshot,
        analysisDate: FinancialDate,
        reportingCurrency: Currency
    ) -> UUID? {
        ledger.monthEndBaselineHistory.baselines
            .filter {
                $0.reportingCurrency
                    == reportingCurrency
                    && !$0.cutoff.isAfter(analysisDate)
                    && !ledger.monthEndBaselineHistory
                        .isSuperseded($0.id)
            }.max {
                cashSafetyDateKey($0.cutoff)
                    < cashSafetyDateKey($1.cutoff)
            }?.id
    }
}

public struct CashSafetyForecastEngine: Sendable {
    public static let maximumEvidenceAgeDays = 45

    public init() {}

    public func forecast(
        ledger: LedgerSnapshot,
        analysisDate: FinancialDate,
        reportingCurrency: Currency,
        createdAt: Date,
        timeZone: TimeZone = .current,
        occurrenceHistory:
            ExpectedCashOccurrenceHistory? = nil
    ) throws -> CashSafetyForecast {
        guard FinancialDate.businessDate(
            from: createdAt,
            timeZone: timeZone
        ) == analysisDate else {
            throw CashSafetyForecastError
                .invalidAnalysisDate
        }
        let horizon = CashSafetyDateMath.addingDays(
            CashSafetyForecast.horizonDays,
            to: analysisDate
        )!
        let baseline = latestBaseline(
            ledger: ledger,
            analysisDate: analysisDate,
            reportingCurrency: reportingCurrency
        )
        var gaps: Set<CashSafetyForecastGap> = []
        if let baseline {
            if baseline.status == .incomplete {
                gaps.insert(
                    .incompleteMonthEndBaseline(
                        baseline.id
                    )
                )
            }
            if CashSafetyDateMath.days(
                from: baseline.cutoff,
                to: analysisDate
            ) > Self.maximumEvidenceAgeDays {
                gaps.insert(
                    .staleMonthEndBaseline(baseline.id)
                )
            }
        } else {
            gaps.insert(.missingMonthEndBaseline)
        }

        var lower = Money.zero(
            currency: reportingCurrency
        )
        var upper = lower
        var accountBalances: [UUID: Money] = [:]
        var incompleteAccountIDs: Set<UUID> = []
        let accountByID = Dictionary(
            uniqueKeysWithValues:
                ledger.accounts.map { ($0.id, $0) }
        )
        for asset in ledger.portfolio.activeAssets
        where (asset.category == .cash
            || asset.category == .deposit)
            && asset.liquidity == .high {
            if let accountID = asset.accountID {
                guard let account = accountByID[accountID],
                      !account.isArchived,
                      account.accessibility
                        == .immediatelyAvailable else {
                    continue
                }
            }
            guard let valuation = ledger.portfolio
                .valuations.filter({
                    $0.assetID == asset.id
                        && $0.asOf <= createdAt
                }).max(by: {
                    $0.asOf < $1.asOf
                }) else {
                gaps.insert(
                    .missingCashValuation(asset.id)
                )
                continue
            }
            if createdAt.timeIntervalSince(
                valuation.asOf
            ) > Double(
                Self.maximumEvidenceAgeDays * 86_400
            ) {
                gaps.insert(
                    .staleCashEvidence(asset.id)
                )
            }
            do {
                let converted =
                    try ledger.exchangeRateBook.convert(
                        valuation.value,
                        to: reportingCurrency
                    )
                lower = try lower.adding(converted)
                upper = try upper.adding(converted)
                if let accountID = asset.accountID {
                    let existing = accountBalances[
                        accountID,
                        default: Money.zero(
                            currency: reportingCurrency
                        )
                    ]
                    accountBalances[accountID] =
                        try existing.adding(converted)
                }
            } catch ExchangeRateBookError.missingRate {
                gaps.insert(
                    .missingExchangeRate(
                        assetID: asset.id,
                        currency: asset.currency
                    )
                )
                if let accountID = asset.accountID {
                    incompleteAccountIDs.insert(
                        accountID
                    )
                }
            }
        }

        let planned = plannedOccurrences(
            ledger: ledger,
            occurrenceHistory: occurrenceHistory,
            analysisDate: analysisDate,
            horizon: horizon
        )
        var converted: [CashSafetyConvertedOccurrence] = []
        for item in planned {
            do {
                converted.append(
                    CashSafetyConvertedOccurrence(
                        item: item,
                        minimum:
                            try ledger.exchangeRateBook
                                .convert(
                                    item.event.amount.minimum,
                                    to: reportingCurrency
                                ),
                        maximum:
                            try ledger.exchangeRateBook
                                .convert(
                                    item.event.amount.maximum,
                                    to: reportingCurrency
                                )
                    )
                )
            } catch ExchangeRateBookError.missingRate {
                gaps.insert(
                    .missingEventExchangeRate(
                        eventVersionID:
                            item.event.id,
                        currency: item.event.amount
                            .minimum.currency
                    )
                )
                if let accountID = item.accountID {
                    incompleteAccountIDs.insert(
                        accountID
                    )
                }
            }
        }
        let points = try cashSafetyPoints(
            initialLower: lower,
            initialUpper: upper,
            occurrences: converted,
            analysisDate: analysisDate,
            horizon: horizon
        )
        let occurrencesByAccount = Dictionary(
            grouping: converted.compactMap {
                value in
                value.item.accountID.map {
                    ($0, value)
                }
            },
            by: { $0.0 }
        )
        let accountIDs = Set(accountBalances.keys)
            .union(occurrencesByAccount.keys)
        let accountForecasts = try accountIDs.map {
            accountID in
            let starting = accountBalances[
                accountID,
                default: Money.zero(
                    currency: reportingCurrency
                )
            ]
            return try AccountCashSafetyForecast(
                accountID: accountID,
                points: cashSafetyPoints(
                    initialLower: starting,
                    initialUpper: starting,
                    occurrences:
                        occurrencesByAccount[
                            accountID,
                            default: []
                        ].map(\.1),
                    analysisDate: analysisDate,
                    horizon: horizon
                ),
                isComplete:
                    !incompleteAccountIDs.contains(
                        accountID
                    )
            )
        }.sorted {
            $0.accountID.uuidString
                < $1.accountID.uuidString
        }
        let unassigned = converted.filter {
            $0.item.accountID == nil
        }
        var unassignedLower = Money.zero(
            currency: reportingCurrency
        )
        var unassignedUpper = unassignedLower
        for item in unassigned {
            let deltas = try cashSafetyDeltas(
                item
            )
            unassignedLower = try unassignedLower
                .adding(deltas.lower)
            unassignedUpper = try unassignedUpper
                .adding(deltas.upper)
        }
        let eventVersionIDs = Array(
            Set(planned.map { $0.event.id })
        ).sorted {
            $0.uuidString < $1.uuidString
        }
        return try CashSafetyForecast(
            baselineID: baseline?.id,
            sourceLedgerRevision: ledger.revision,
            analysisDate: analysisDate,
            reportingCurrency: reportingCurrency,
            createdAt: createdAt,
            eventVersionIDs: eventVersionIDs,
            occurrenceIDs: planned.compactMap(
                \.occurrenceID
            ),
            points: points,
            accountForecasts: accountForecasts,
            unassignedOccurrenceCount:
                planned.count {
                    $0.accountID == nil
                },
            unassignedNetLowerAmount:
                unassignedLower,
            unassignedNetUpperAmount:
                unassignedUpper,
            gaps: Array(gaps)
        )
    }

    private func plannedOccurrences(
        ledger: LedgerSnapshot,
        occurrenceHistory:
            ExpectedCashOccurrenceHistory?,
        analysisDate: FinancialDate,
        horizon: FinancialDate
    ) -> [CashSafetyPlannedOccurrence] {
        if let occurrenceHistory,
           !occurrenceHistory.occurrences.isEmpty {
            let versions = Dictionary(
                uniqueKeysWithValues:
                    ledger.expectedCashEventHistory
                        .versions.map { ($0.id, $0) }
            )
            let latestVersionIDs = Set(
                ledger.expectedCashEventHistory
                    .latest.map(\.id)
            )
            return occurrenceHistory.occurrences
                .compactMap { occurrence in
                    guard latestVersionIDs.contains(
                        occurrence.eventVersionID
                    ),
                    occurrenceHistory.status(
                        for: occurrence,
                        on: analysisDate
                    ) == .futurePending,
                    occurrence.scheduledDate.isAfter(
                        analysisDate
                    ),
                    !occurrence.scheduledDate.isAfter(
                        horizon
                    ),
                    let event =
                        versions[
                            occurrence.eventVersionID
                        ] else {
                        return nil
                    }
                    return CashSafetyPlannedOccurrence(
                        event: event,
                        date: occurrence.scheduledDate,
                        occurrenceID: occurrence.id,
                        accountID: occurrence.accountID
                    )
                }.sorted(by: cashSafetyOccurrencePrecedes)
        }
        return ledger.expectedCashEventHistory.latest
            .filter {
                $0.occurrenceDate.isAfter(
                    analysisDate
                )
                    && !$0.occurrenceDate.isAfter(
                        horizon
                    )
            }.map {
                CashSafetyPlannedOccurrence(
                    event: $0,
                    date: $0.occurrenceDate,
                    occurrenceID: nil,
                    accountID: $0.accountID
                )
            }.sorted(by: cashSafetyOccurrencePrecedes)
    }

    private func cashSafetyPoints(
        initialLower: Money,
        initialUpper: Money,
        occurrences:
            [CashSafetyConvertedOccurrence],
        analysisDate: FinancialDate,
        horizon: FinancialDate
    ) throws -> [CashSafetyPoint] {
        var lower = initialLower
        var upper = initialUpper
        let grouped = Dictionary(
            grouping: occurrences,
            by: { $0.item.date }
        )
        var points = [
            try CashSafetyPoint(
                date: analysisDate,
                lowerBalance: lower,
                upperBalance: upper
            )
        ]
        for date in grouped.keys.sorted(by: {
            cashSafetyDateKey($0)
                < cashSafetyDateKey($1)
        }) {
            for item in grouped[date]!.sorted(by: {
                cashSafetyOccurrencePrecedes(
                    $0.item,
                    $1.item
                )
            }) {
                let deltas = try cashSafetyDeltas(
                    item
                )
                lower = try lower.adding(deltas.lower)
                upper = try upper.adding(deltas.upper)
            }
            points.append(
                try CashSafetyPoint(
                    date: date,
                    lowerBalance: lower,
                    upperBalance: upper
                )
            )
        }
        if points.last?.date != horizon {
            points.append(
                try CashSafetyPoint(
                    date: horizon,
                    lowerBalance: lower,
                    upperBalance: upper
                )
            )
        }
        return points
    }

    private func cashSafetyDeltas(
        _ item: CashSafetyConvertedOccurrence
    ) throws -> (lower: Money, upper: Money) {
        switch item.item.event.direction {
        case .inflow:
            return (item.minimum, item.maximum)
        case .outflow:
            return (
                try Money.zero(
                    currency: item.maximum.currency
                ).subtracting(item.maximum),
                try Money.zero(
                    currency: item.minimum.currency
                ).subtracting(item.minimum)
            )
        }
    }

    private func latestBaseline(
        ledger: LedgerSnapshot,
        analysisDate: FinancialDate,
        reportingCurrency: Currency
    ) -> MonthEndFinancialBaseline? {
        ledger.monthEndBaselineHistory.baselines
            .filter {
                $0.reportingCurrency
                    == reportingCurrency
                    && !$0.cutoff.isAfter(analysisDate)
                    && !ledger.monthEndBaselineHistory
                        .isSuperseded($0.id)
            }.max {
                cashSafetyDateKey($0.cutoff)
                    < cashSafetyDateKey($1.cutoff)
            }
    }
}

private struct CashSafetyPlannedOccurrence {
    let event: ExpectedCashEventVersion
    let date: FinancialDate
    let occurrenceID: UUID?
    let accountID: UUID?
}

private struct CashSafetyConvertedOccurrence {
    let item: CashSafetyPlannedOccurrence
    let minimum: Money
    let maximum: Money
}

private func cashSafetyOccurrencePrecedes(
    _ lhs: CashSafetyPlannedOccurrence,
    _ rhs: CashSafetyPlannedOccurrence
) -> Bool {
    if lhs.date != rhs.date {
        return cashSafetyDateKey(lhs.date)
            < cashSafetyDateKey(rhs.date)
    }
    return (lhs.occurrenceID ?? lhs.event.id)
        .uuidString
        < (rhs.occurrenceID ?? rhs.event.id)
            .uuidString
}

private enum CashSafetyDateMath {
    static func addingDays(
        _ days: Int,
        to date: FinancialDate
    ) -> FinancialDate? {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let result = calendar.date(
            byAdding: .day,
            value: days,
            to: date.utcStartDate
        ),
        let components =
            BusinessDateValidator.supportedComponents(
                for: result,
                calendar: calendar
            ) else {
            return nil
        }
        return try? FinancialDate(
            year: components.year,
            month: components.month,
            day: components.day
        )
    }

    static func days(
        from start: FinancialDate,
        to end: FinancialDate
    ) -> Int {
        BusinessDateValidator.utcGregorianCalendar()
            .dateComponents(
                [.day],
                from: start.utcStartDate,
                to: end.utcStartDate
            ).day ?? .max
    }
}

private func cashSafetyDateKey(
    _ date: FinancialDate
) -> Int {
    date.year * 10_000 + date.month * 100 + date.day
}

private func cashSafetyGapKey(
    _ gap: CashSafetyForecastGap
) -> String {
    switch gap {
    case .missingMonthEndBaseline:
        return "0"
    case .incompleteMonthEndBaseline(let id):
        return "1-\(id.uuidString)"
    case .staleMonthEndBaseline(let id):
        return "2-\(id.uuidString)"
    case .missingCashValuation(let id):
        return "3-\(id.uuidString)"
    case .staleCashEvidence(let id):
        return "4-\(id.uuidString)"
    case .missingExchangeRate(let id, let currency):
        return "5-\(id.uuidString)-\(currency.rawValue)"
    case .missingEventExchangeRate(let id, let currency):
        return "6-\(id.uuidString)-\(currency.rawValue)"
    }
}

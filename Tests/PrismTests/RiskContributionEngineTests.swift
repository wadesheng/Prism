import Foundation
import Testing
@testable import Prism

private func contributionDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func contributionDate(
    _ year: Int,
    _ month: Int,
    _ day: Int
) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return try #require(
        calendar.date(from: DateComponents(year: year, month: month, day: day))
    )
}

private func contributionObservation(
    _ value: String,
    from start: Date,
    to end: Date
) throws -> PeriodReturnObservation {
    try PeriodReturnObservation(
        start: start,
        end: end,
        returnRate: contributionDecimal(value)
    )
}

private func monthlyContributionObservations(
    _ values: [String],
    day: Int = 1
) throws -> [PeriodReturnObservation] {
    var observations: [PeriodReturnObservation] = []
    for (index, value) in values.enumerated() {
        observations.append(
            try contributionObservation(
                value,
                from: contributionDate(2026, index + 1, day),
                to: contributionDate(2026, index + 2, day)
            )
        )
    }
    return observations
}

private func contributionSeries(
    id: UUID,
    values: [String],
    basis: RiskReturnSeriesBasis = .marketPrice,
    day: Int = 1
) throws -> RiskAssetReturnSeries {
    try RiskAssetReturnSeries(
        assetID: id,
        basis: basis,
        observations: monthlyContributionObservations(values, day: day)
    )
}

private func contributionWeight(
    id: UUID,
    _ value: String
) throws -> RiskAssetWeight {
    try RiskAssetWeight(assetID: id, weight: contributionDecimal(value))
}

private func contributionInput(
    series: [RiskAssetReturnSeries],
    weights: [RiskAssetWeight],
    frequency: RiskSamplingFrequency = .monthly,
    scope: RiskSeriesScope = .marketPricedAssets,
    asOf: Date? = nil
) throws -> RiskContributionInput {
    try RiskContributionInput(
        series: series,
        weights: weights,
        frequency: frequency,
        scope: scope,
        asOf: asOf ?? contributionDate(2026, 4, 15)
    )
}

private func requireContributionMetrics(
    _ result: RiskContributionResult
) throws -> RiskContributionMetrics {
    guard case let .available(metrics) = result.outcome else {
        Issue.record("Expected available risk-contribution metrics")
        throw TestFailure.unexpectedOutcome
    }
    return metrics
}

private func requireContributionUnavailable(
    _ result: RiskContributionResult
) throws -> RiskContributionUnavailableReason {
    guard case let .unavailable(reason) = result.outcome else {
        Issue.record("Expected a typed unavailable risk-contribution outcome")
        throw TestFailure.unexpectedOutcome
    }
    return reason
}

private func expectContributionClose(
    _ actual: Decimal,
    _ expected: String,
    tolerance: Decimal = Decimal(string: "0.000000000000001")!
) throws {
    let expectedValue = try contributionDecimal(expected)
    let difference = actual >= expectedValue
        ? actual - expectedValue
        : expectedValue - actual
    #expect(difference <= tolerance)
}

private enum TestFailure: Error {
    case unexpectedOutcome
    case missingContribution
}

@Suite("Asset risk contribution engine")
struct RiskContributionEngineTests {
    private let assetA = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let assetB = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

    @Test("Weights are finite, positive and no greater than one")
    func weightValidation() throws {
        #expect(throws: (any Error).self) {
            try RiskAssetWeight(assetID: assetA, weight: .zero)
        }
        #expect(throws: (any Error).self) {
            try RiskAssetWeight(assetID: assetA, weight: -1)
        }
        #expect(throws: (any Error).self) {
            try RiskAssetWeight(assetID: assetA, weight: 1.01)
        }
        #expect(throws: (any Error).self) {
            try RiskAssetWeight(assetID: assetA, weight: .nan)
        }
        #expect(try RiskAssetWeight(assetID: assetA, weight: 1).weight == 1)
    }

    @Test("Empty input and too-short series remain explicitly unavailable")
    func emptyAndInsufficientInput() throws {
        let empty = RiskContributionEngine().analyze(
            try contributionInput(series: [], weights: [])
        )
        guard case .emptyInput = try requireContributionUnavailable(empty) else {
            Issue.record("Expected emptyInput")
            return
        }

        let insufficient = RiskContributionEngine().analyze(
            try contributionInput(
                series: [contributionSeries(id: assetA, values: ["0.1"])],
                weights: [contributionWeight(id: assetA, "1")],
                asOf: contributionDate(2026, 2, 15)
            )
        )
        guard case let .insufficientSamples(assetID, required, actual)
            = try requireContributionUnavailable(insufficient) else {
            Issue.record("Expected insufficientSamples")
            return
        }
        #expect(assetID == assetA)
        #expect(required == 2)
        #expect(actual == 1)
    }

    @Test("Two-asset monthly fixture produces sample covariance and reconciled contributions")
    func twoAssetMonthlyGolden() throws {
        let input = try contributionInput(
            series: [
                contributionSeries(id: assetA, values: ["0.10", "-0.05", "0"]),
                contributionSeries(id: assetB, values: ["0.02", "0.03", "-0.01"])
            ],
            weights: [
                contributionWeight(id: assetA, "0.6"),
                contributionWeight(id: assetB, "0.4")
            ]
        )

        let result = RiskContributionEngine().analyze(input)
        let metrics = try requireContributionMetrics(result)

        #expect(result.formulaVersion == "asset-risk-contribution-v1")
        #expect(result.alignmentPolicyVersion == "risk-series-alignment-v1")
        #expect(result.effectiveSampleCount == 3)
        #expect(result.observationWindow?.start == (try contributionDate(2026, 1, 1)))
        #expect(result.observationWindow?.end == (try contributionDate(2026, 4, 1)))
        #expect(metrics.periodicSampleCovariance.orderedAssetIDs == [assetA, assetB])
        #expect(metrics.periodicSampleCovariance.sampleCount == 3)
        #expect(metrics.periodicSampleCovariance.periodicValues.count == 4)
        try expectContributionClose(
            metrics.periodicSampleCovariance.periodicValues[0],
            "0.0058333333333333333"
        )
        try expectContributionClose(
            metrics.periodicSampleCovariance.periodicValues[1],
            "-0.0000833333333333333"
        )
        try expectContributionClose(
            metrics.periodicSampleCovariance.periodicValues[2],
            "-0.0000833333333333333"
        )
        try expectContributionClose(
            metrics.periodicSampleCovariance.periodicValues[3],
            "0.0004333333333333333"
        )
        #expect(metrics.covarianceCondition == .fullRank(dimension: 2))
        try expectContributionClose(metrics.annualizedPortfolioVolatility, "0.1598499296215047")

        let a = try #require(metrics.contributions.first(where: { $0.assetID == assetA }))
        let b = try #require(metrics.contributions.first(where: { $0.assetID == assetB }))
        try expectContributionClose(a.marginalContributionToAnnualizedVolatility, "0.2602440933099012")
        try expectContributionClose(a.componentContributionToAnnualizedVolatility, "0.1561464559859407")
        try expectContributionClose(a.shareOfPortfolioVolatility, "0.9768315591734502")
        try expectContributionClose(b.marginalContributionToAnnualizedVolatility, "0.00925868408890995")
        try expectContributionClose(b.componentContributionToAnnualizedVolatility, "0.00370347363556398")
        try expectContributionClose(b.shareOfPortfolioVolatility, "0.0231684408265498")
        try expectContributionClose(metrics.componentSum, "0.1598499296215047")
        try expectContributionClose(metrics.reconciliationResidual, "0", tolerance: 0.000000000001)
    }

    @Test("Series, observations and weights are canonicalized independently of input order")
    func inputOrderDoesNotChangeResult() throws {
        let firstA = try contributionSeries(id: assetA, values: ["0.10", "-0.05", "0"])
        let firstB = try contributionSeries(id: assetB, values: ["0.02", "0.03", "-0.01"])
        let canonical = RiskContributionEngine().analyze(
            try contributionInput(
                series: [firstA, firstB],
                weights: [
                    contributionWeight(id: assetA, "0.6"),
                    contributionWeight(id: assetB, "0.4")
                ]
            )
        )
        let reversed = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    RiskAssetReturnSeries(
                        assetID: assetB,
                        basis: firstB.basis,
                        observations: Array(firstB.observations.reversed())
                    ),
                    RiskAssetReturnSeries(
                        assetID: assetA,
                        basis: firstA.basis,
                        observations: Array(firstA.observations.reversed())
                    )
                ],
                weights: [
                    contributionWeight(id: assetB, "0.4"),
                    contributionWeight(id: assetA, "0.6")
                ]
            )
        )

        #expect(reversed == canonical)
    }

    @Test("A diversifying asset may have a negative component contribution")
    func negativeContributionIsPreserved() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0.1", "-0.1", "0"]),
                    contributionSeries(id: assetB, values: ["-0.2", "0.2", "0.2"])
                ],
                weights: [
                    contributionWeight(id: assetA, "0.5"),
                    contributionWeight(id: assetB, "0.5")
                ]
            )
        )

        let metrics = try requireContributionMetrics(result)
        let a = try #require(metrics.contributions.first(where: { $0.assetID == assetA }))
        let b = try #require(metrics.contributions.first(where: { $0.assetID == assetB }))
        try expectContributionClose(a.componentContributionToAnnualizedVolatility, "-0.1133893419027681682")
        try expectContributionClose(a.shareOfPortfolioVolatility, "-0.4285714285714285714")
        try expectContributionClose(b.componentContributionToAnnualizedVolatility, "0.3779644730092272272")
        try expectContributionClose(b.shareOfPortfolioVolatility, "1.4285714285714285714")
        try expectContributionClose(metrics.annualizedPortfolioVolatility, "0.2645751311064590591")
        try expectContributionClose(metrics.componentSum, "0.2645751311064590591")
    }

    @Test("A non-zero rank-one covariance matrix remains usable")
    func singularRankOneIsAvailable() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0.1", "0", "-0.1"]),
                    contributionSeries(id: assetB, values: ["0.2", "0", "-0.2"])
                ],
                weights: [
                    contributionWeight(id: assetA, "0.5"),
                    contributionWeight(id: assetB, "0.5")
                ]
            )
        )

        let metrics = try requireContributionMetrics(result)
        #expect(metrics.covarianceCondition == .singular(rank: 1, dimension: 2))
        #expect(metrics.annualizedPortfolioVolatility > .zero)
    }

    @Test("A single asset reconciles all portfolio volatility to itself")
    func singleAssetContribution() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0.1", "0", "-0.1"])
                ],
                weights: [contributionWeight(id: assetA, "1")]
            )
        )

        let metrics = try requireContributionMetrics(result)
        let contribution = try #require(metrics.contributions.first)
        #expect(metrics.covarianceCondition == .fullRank(dimension: 1))
        try expectContributionClose(
            metrics.annualizedPortfolioVolatility,
            "0.34641016151377546"
        )
        #expect(contribution.weight == 1)
        #expect(
            contribution.componentContributionToAnnualizedVolatility
                == metrics.componentSum
        )
        try expectContributionClose(contribution.shareOfPortfolioVolatility, "1")
    }

    @Test("Reconciliation tolerance scales for large but finite return series")
    func largeValueReconciliation() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0", "10000", "12345.67"])
                ],
                weights: [contributionWeight(id: assetA, "1")]
            )
        )

        let metrics = try requireContributionMetrics(result)
        #expect(metrics.annualizedPortfolioVolatility > 10_000)
        #expect(
            metrics.reconciliationResidual
                <= RiskContributionEngine.reconciliationTolerance(
                    for: metrics.annualizedPortfolioVolatility
                )
        )
    }

    @Test("Rank detection is invariant to independent assets with very different scales")
    func scaleInvariantFullRank() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["1", "-1", "1", "-1"]),
                    contributionSeries(
                        id: assetB,
                        values: ["0.000000001", "-0.000000001", "-0.000000001", "0.000000001"]
                    )
                ],
                weights: [
                    contributionWeight(id: assetA, "0.5"),
                    contributionWeight(id: assetB, "0.5")
                ],
                asOf: contributionDate(2026, 5, 1)
            )
        )

        let metrics = try requireContributionMetrics(result)
        #expect(metrics.covarianceCondition == .fullRank(dimension: 2))
    }

    @Test("Standalone metrics reject incoherent condition and excessive residual")
    func metricsSelfValidation() throws {
        let matrix = try RiskCovarianceMatrix(
            orderedAssetIDs: [assetA],
            periodicValues: [1],
            sampleCount: 2
        )
        let contribution = try AssetRiskContribution(
            assetID: assetA,
            weight: 1,
            marginalContributionToAnnualizedVolatility: 2,
            componentContributionToAnnualizedVolatility: 2,
            shareOfPortfolioVolatility: 2
        )
        #expect(throws: RiskContributionValidationError.invalidMetrics) {
            try RiskContributionMetrics(
                periodicSampleCovariance: matrix,
                covarianceCondition: .fullRank(dimension: 1),
                annualizedPortfolioVolatility: 1,
                contributions: [contribution],
                componentSum: 2,
                reconciliationResidual: 1
            )
        }

        let valid = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0.1", "0", "-0.1"])
                ],
                weights: [contributionWeight(id: assetA, "1")]
            )
        )
        let validMetrics = try requireContributionMetrics(valid)
        #expect(throws: RiskContributionValidationError.invalidMetrics) {
            try RiskContributionMetrics(
                periodicSampleCovariance: validMetrics.periodicSampleCovariance,
                covarianceCondition: .singular(rank: 0, dimension: 1),
                annualizedPortfolioVolatility: validMetrics.annualizedPortfolioVolatility,
                contributions: validMetrics.contributions,
                componentSum: validMetrics.componentSum,
                reconciliationResidual: validMetrics.reconciliationResidual
            )
        }
    }

    @Test("Analysis input enforces a bounded synchronous work budget")
    func inputResourceLimit() throws {
        let series = try (0...RiskContributionEngine.maximumAssetCount).map { _ in
            try RiskAssetReturnSeries(
                assetID: UUID(),
                basis: .marketPrice,
                observations: []
            )
        }

        #expect(throws: (any Error).self) {
            try RiskContributionInput(
                series: series,
                weights: [],
                frequency: .monthly,
                scope: .marketPricedAssets,
                asOf: contributionDate(2026, 1, 1)
            )
        }
    }

    @Test("Covariance decoding rejects oversized dimensions before matrix work")
    func covarianceDecodeResourceLimit() throws {
        let oversizedIDs = (0...RiskContributionEngine.maximumAssetCount).map { _ in
            UUID()
        }
        #expect(throws: RiskContributionValidationError.invalidCovarianceMatrix) {
            try RiskCovarianceMatrix(
                orderedAssetIDs: oversizedIDs,
                periodicValues: [],
                sampleCount: 2
            )
        }

        let payload: [String: Any] = [
            "orderedAssetIDs": oversizedIDs.map(\.uuidString),
            "periodicValues": [],
            "sampleCount": 2
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(RiskCovarianceMatrix.self, from: data)
        }
    }

    @Test("A constant portfolio has a typed zero-volatility outcome")
    func zeroVolatilityIsUnavailable() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0.01", "0.01", "0.01"]),
                    contributionSeries(id: assetB, values: ["-0.02", "-0.02", "-0.02"])
                ],
                weights: [
                    contributionWeight(id: assetA, "0.5"),
                    contributionWeight(id: assetB, "0.5")
                ]
            )
        )

        let reason = try requireContributionUnavailable(result)
        guard case .zeroPortfolioVolatility = reason else {
            Issue.record("Expected zeroPortfolioVolatility, got \(reason)")
            return
        }
    }

    @Test("Duplicate, missing, orphaned and non-unit weights are rejected explicitly")
    func weightTopologyValidation() throws {
        let a = try contributionSeries(id: assetA, values: ["0.1", "0", "-0.1"])
        let b = try contributionSeries(id: assetB, values: ["0.2", "0", "-0.2"])
        let aWeight = try contributionWeight(id: assetA, "0.6")
        let bWeight = try contributionWeight(id: assetB, "0.4")

        let duplicateSeries = RiskContributionEngine().analyze(
            try contributionInput(series: [a, a], weights: [aWeight])
        )
        guard case let .duplicateSeriesID(duplicateSeriesID)
            = try requireContributionUnavailable(duplicateSeries) else {
            Issue.record("Expected duplicateSeriesID")
            return
        }
        #expect(duplicateSeriesID == assetA)

        let duplicateWeight = RiskContributionEngine().analyze(
            try contributionInput(series: [a, b], weights: [aWeight, aWeight, bWeight])
        )
        guard case let .duplicateWeightID(duplicateWeightID)
            = try requireContributionUnavailable(duplicateWeight) else {
            Issue.record("Expected duplicateWeightID")
            return
        }
        #expect(duplicateWeightID == assetA)

        let missingWeight = RiskContributionEngine().analyze(
            try contributionInput(series: [a, b], weights: [aWeight])
        )
        guard case let .missingWeight(missingWeightID)
            = try requireContributionUnavailable(missingWeight) else {
            Issue.record("Expected missingWeight")
            return
        }
        #expect(missingWeightID == assetB)

        let orphanWeight = RiskContributionEngine().analyze(
            try contributionInput(series: [a], weights: [aWeight, bWeight])
        )
        guard case let .orphanWeight(orphanWeightID)
            = try requireContributionUnavailable(orphanWeight) else {
            Issue.record("Expected orphanWeight")
            return
        }
        #expect(orphanWeightID == assetB)

        let wrongSum = RiskContributionEngine().analyze(
            try contributionInput(
                series: [a, b],
                weights: [
                    contributionWeight(id: assetA, "0.6"),
                    contributionWeight(id: assetB, "0.3")
                ]
            )
        )
        guard case let .weightSumNotOne(actual) = try requireContributionUnavailable(wrongSum) else {
            Issue.record("Expected weightSumNotOne")
            return
        }
        #expect(actual == 0.9)
    }

    @Test("Scope requires its matching return-series basis")
    func scopeBasisValidation() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0.1", "0", "-0.1"]),
                    contributionSeries(
                        id: assetB,
                        values: ["0.2", "0", "-0.2"],
                        basis: .synchronizedPortfolioValuation
                    )
                ],
                weights: [
                    contributionWeight(id: assetA, "0.5"),
                    contributionWeight(id: assetB, "0.5")
                ]
            )
        )

        guard case let .incompatibleBasis(assetID, expected, actual)
            = try requireContributionUnavailable(result) else {
            Issue.record("Expected incompatibleBasis")
            return
        }
        #expect(assetID == assetB)
        #expect(expected == .marketPrice)
        #expect(actual == .synchronizedPortfolioValuation)
    }

    @Test("Whole-portfolio synchronized valuations do not claim daily support")
    func unsupportedScopeFrequency() throws {
        let dates = [
            try contributionDate(2026, 1, 5),
            try contributionDate(2026, 1, 6),
            try contributionDate(2026, 1, 7)
        ]
        let observations = [
            try contributionObservation("0.01", from: dates[0], to: dates[1]),
            try contributionObservation("-0.01", from: dates[1], to: dates[2])
        ]
        let series = try RiskAssetReturnSeries(
            assetID: assetA,
            basis: .synchronizedPortfolioValuation,
            observations: observations
        )
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [series],
                weights: [contributionWeight(id: assetA, "1")],
                frequency: .tradingDaily,
                scope: .wholePortfolioSynchronizedValuations,
                asOf: contributionDate(2026, 1, 8)
            )
        )

        guard case let .unsupportedScopeFrequency(scope, frequency)
            = try requireContributionUnavailable(result) else {
            Issue.record("Expected unsupportedScopeFrequency")
            return
        }
        #expect(scope == .wholePortfolioSynchronizedValuations)
        #expect(frequency == .tradingDaily)
    }

    @Test("Duplicate intervals and gaps are not silently repaired")
    func duplicateAndNonContiguousIntervals() throws {
        let observations = try monthlyContributionObservations(["0.1", "0", "-0.1"])
        let duplicate = try RiskAssetReturnSeries(
            assetID: assetA,
            basis: .marketPrice,
            observations: [observations[0], observations[0], observations[1]]
        )
        let duplicateResult = RiskContributionEngine().analyze(
            try contributionInput(
                series: [duplicate],
                weights: [contributionWeight(id: assetA, "1")]
            )
        )
        guard case let .duplicateObservationInterval(assetID, start, end)
            = try requireContributionUnavailable(duplicateResult) else {
            Issue.record("Expected duplicateObservationInterval")
            return
        }
        #expect(assetID == assetA)
        #expect(start == observations[0].start)
        #expect(end == observations[0].end)

        let gap = try RiskAssetReturnSeries(
            assetID: assetA,
            basis: .marketPrice,
            observations: [observations[0], observations[2]]
        )
        let gapResult = RiskContributionEngine().analyze(
            try contributionInput(
                series: [gap],
                weights: [contributionWeight(id: assetA, "1")]
            )
        )
        guard case let .nonContiguousObservations(assetID, previousEnd, nextStart)
            = try requireContributionUnavailable(gapResult) else {
            Issue.record("Expected nonContiguousObservations")
            return
        }
        #expect(assetID == assetA)
        #expect(previousEnd == observations[0].end)
        #expect(nextStart == observations[2].start)
    }

    @Test("Declared sampling frequency must match every interval")
    func incompatibleFrequency() throws {
        let dates = [
            try contributionDate(2026, 1, 1),
            try contributionDate(2026, 1, 8),
            try contributionDate(2026, 1, 15)
        ]
        let series = try RiskAssetReturnSeries(
            assetID: assetA,
            basis: .marketPrice,
            observations: [
                contributionObservation("0.1", from: dates[0], to: dates[1]),
                contributionObservation("-0.1", from: dates[1], to: dates[2])
            ]
        )
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [series],
                weights: [contributionWeight(id: assetA, "1")],
                frequency: .monthly,
                asOf: contributionDate(2026, 1, 20)
            )
        )

        guard case let .incompatibleFrequency(assetID, observationIndex)
            = try requireContributionUnavailable(result) else {
            Issue.record("Expected incompatibleFrequency")
            return
        }
        #expect(assetID == assetA)
        #expect(observationIndex == 0)
    }

    @Test("Every asset must use the same observation intervals")
    func unalignedSeries() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0.1", "0", "-0.1"]),
                    contributionSeries(
                        id: assetB,
                        values: ["0.2", "0", "-0.2"],
                        day: 15
                    )
                ],
                weights: [
                    contributionWeight(id: assetA, "0.5"),
                    contributionWeight(id: assetB, "0.5")
                ],
                asOf: contributionDate(2026, 4, 20)
            )
        )

        guard case let .unalignedObservation(assetID, observationIndex)
            = try requireContributionUnavailable(result) else {
            Issue.record("Expected unalignedObservation")
            return
        }
        #expect(assetID == assetB)
        #expect(observationIndex == 0)
    }

    @Test("Future and stale windows are explicit, using the monthly 45-day limit")
    func freshnessValidation() throws {
        let series = try contributionSeries(id: assetA, values: ["0.1", "0", "-0.1"])
        let weights = [try contributionWeight(id: assetA, "1")]

        let future = RiskContributionEngine().analyze(
            try contributionInput(
                series: [series],
                weights: weights,
                asOf: contributionDate(2026, 3, 15)
            )
        )
        guard case let .futureObservationEnd(futureEnd)
            = try requireContributionUnavailable(future) else {
            Issue.record("Expected futureObservationEnd")
            return
        }
        #expect(futureEnd == (try contributionDate(2026, 4, 1)))

        let staleAsOf = try contributionDate(2026, 6, 1)
        let stale = RiskContributionEngine().analyze(
            try contributionInput(series: [series], weights: weights, asOf: staleAsOf)
        )
        guard case let .staleObservations(lastEnd, decodedAsOf, maximumAgeDays)
            = try requireContributionUnavailable(stale) else {
            Issue.record("Expected staleObservations")
            return
        }
        #expect(lastEnd == (try contributionDate(2026, 4, 1)))
        #expect(decodedAsOf == staleAsOf)
        #expect(maximumAgeDays == 45)
    }

    @Test("Daily and weekly freshness accept their exact boundaries and reject the next day")
    func dailyAndWeeklyFreshnessBoundaries() throws {
        let dailyDates = [
            try contributionDate(2026, 1, 1),
            try contributionDate(2026, 1, 2),
            try contributionDate(2026, 1, 3)
        ]
        let dailySeries = try RiskAssetReturnSeries(
            assetID: assetA,
            basis: .marketPrice,
            observations: [
                contributionObservation("0.1", from: dailyDates[0], to: dailyDates[1]),
                contributionObservation("-0.1", from: dailyDates[1], to: dailyDates[2])
            ]
        )
        let dailyBoundary = RiskContributionEngine().analyze(
            try contributionInput(
                series: [dailySeries],
                weights: [contributionWeight(id: assetA, "1")],
                frequency: .tradingDaily,
                asOf: contributionDate(2026, 1, 10)
            )
        )
        _ = try requireContributionMetrics(dailyBoundary)

        let staleDaily = RiskContributionEngine().analyze(
            try contributionInput(
                series: [dailySeries],
                weights: [contributionWeight(id: assetA, "1")],
                frequency: .tradingDaily,
                asOf: contributionDate(2026, 1, 11)
            )
        )
        guard case let .staleObservations(_, _, dailyMaximumAge)
            = try requireContributionUnavailable(staleDaily) else {
            Issue.record("Expected the eighth day to be stale")
            return
        }
        #expect(dailyMaximumAge == 7)

        let weeklyDates = [
            try contributionDate(2026, 1, 1),
            try contributionDate(2026, 1, 8),
            try contributionDate(2026, 1, 15)
        ]
        let weeklySeries = try RiskAssetReturnSeries(
            assetID: assetA,
            basis: .marketPrice,
            observations: [
                contributionObservation("0.1", from: weeklyDates[0], to: weeklyDates[1]),
                contributionObservation("-0.1", from: weeklyDates[1], to: weeklyDates[2])
            ]
        )
        let weeklyBoundary = RiskContributionEngine().analyze(
            try contributionInput(
                series: [weeklySeries],
                weights: [contributionWeight(id: assetA, "1")],
                frequency: .weekly,
                asOf: contributionDate(2026, 1, 29)
            )
        )
        _ = try requireContributionMetrics(weeklyBoundary)

        let staleWeekly = RiskContributionEngine().analyze(
            try contributionInput(
                series: [weeklySeries],
                weights: [contributionWeight(id: assetA, "1")],
                frequency: .weekly,
                asOf: contributionDate(2026, 1, 30)
            )
        )
        guard case let .staleObservations(_, _, weeklyMaximumAge)
            = try requireContributionUnavailable(staleWeekly) else {
            Issue.record("Expected the fifteenth day to be stale")
            return
        }
        #expect(weeklyMaximumAge == 14)
    }

    @Test("Result Codable round trip preserves evidence and rejects derived-field tampering")
    func resultCodableAndTamperResistance() throws {
        let result = RiskContributionEngine().analyze(
            try contributionInput(
                series: [
                    contributionSeries(id: assetA, values: ["0.10", "-0.05", "0"]),
                    contributionSeries(id: assetB, values: ["0.02", "0.03", "-0.01"])
                ],
                weights: [
                    contributionWeight(id: assetA, "0.6"),
                    contributionWeight(id: assetB, "0.4")
                ]
            )
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let encoded = try encoder.encode(result)
        #expect(try decoder.decode(RiskContributionResult.self, from: encoded) == result)

        var formulaObject = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        formulaObject["formulaVersion"] = "tampered-formula"
        let tamperedFormula = try JSONSerialization.data(withJSONObject: formulaObject)
        #expect(throws: DecodingError.self) {
            try decoder.decode(RiskContributionResult.self, from: tamperedFormula)
        }

        var countObject = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        countObject["effectiveSampleCount"] = 999
        let tamperedCount = try JSONSerialization.data(withJSONObject: countObject)
        #expect(throws: DecodingError.self) {
            try decoder.decode(RiskContributionResult.self, from: tamperedCount)
        }
    }
}

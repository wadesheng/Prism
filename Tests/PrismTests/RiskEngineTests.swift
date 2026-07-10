import Foundation
import Testing
@testable import Prism

private func riskDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func riskDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return try #require(
        calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour)
        )
    )
}

private func periodReturn(
    _ value: String,
    start: Date,
    end: Date
) throws -> PeriodReturnObservation {
    try PeriodReturnObservation(
        start: start,
        end: end,
        returnRate: riskDecimal(value)
    )
}

private func netValue(_ value: String, on date: Date) throws -> PortfolioNetValueObservation {
    try PortfolioNetValueObservation(date: date, netValue: riskDecimal(value))
}

private func exposure(
    id: UUID,
    _ value: String,
    currency: Currency = .usd
) throws -> ConcentrationExposure {
    try ConcentrationExposure(
        id: id,
        value: Money(riskDecimal(value), currency: currency)
    )
}

private func requireRiskAvailable(_ value: RiskValue) throws -> Decimal {
    guard case let .available(result) = value else {
        Issue.record("Expected an available risk value")
        return .nan
    }
    return result
}

private func requireRiskUnavailable(_ value: RiskValue) throws -> RiskUnavailableReason {
    guard case let .unavailable(reason) = value else {
        Issue.record("Expected an unavailable risk value")
        return .nonFiniteCalculation
    }
    return reason
}

private func expectRiskClose(
    _ actual: Decimal,
    _ expected: Decimal,
    tolerance: Decimal = Decimal(string: "0.000000000001")!
) {
    let difference = actual >= expected ? actual - expected : expected - actual
    #expect(difference <= tolerance)
}

@Suite("Risk engine")
struct RiskEngineTests {
    private let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let thirdID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    @Test("Risk observations reject invalid dates, intervals and values")
    func inputValidation() throws {
        let start = try riskDate(2026, 1, 1)
        let end = try riskDate(2026, 2, 1)

        #expect(throws: PeriodReturnObservationError.invalidStart) {
            try PeriodReturnObservation(
                start: Date(timeIntervalSinceReferenceDate: .nan),
                end: end,
                returnRate: .zero
            )
        }
        #expect(throws: PeriodReturnObservationError.invalidEnd) {
            try PeriodReturnObservation(
                start: start,
                end: Date(timeIntervalSinceReferenceDate: .infinity),
                returnRate: .zero
            )
        }
        #expect(throws: PeriodReturnObservationError.invalidInterval) {
            try periodReturn("0", start: start, end: start)
        }
        #expect(throws: PeriodReturnObservationError.invalidReturnRate) {
            try periodReturn("-1.01", start: start, end: end)
        }
        #expect(try periodReturn("-1", start: start, end: end).returnRate == Decimal(-1))

        #expect(throws: PortfolioNetValueObservationError.invalidDate) {
            try PortfolioNetValueObservation(
                date: Date(timeIntervalSinceReferenceDate: .nan),
                netValue: 1
            )
        }
        #expect(throws: PortfolioNetValueObservationError.invalidNetValue) {
            try netValue("-0.01", on: start)
        }
        #expect(throws: ConcentrationExposureError.invalidValue) {
            try exposure(id: firstID, "-0.01")
        }
    }

    @Test("Monthly volatility uses sample variance and records its observation contract")
    func volatilityGolden() throws {
        let first = try periodReturn(
            "0.1",
            start: riskDate(2026, 1, 1),
            end: riskDate(2026, 2, 1)
        )
        let second = try periodReturn(
            "-0.1",
            start: riskDate(2026, 2, 1),
            end: riskDate(2026, 3, 1)
        )
        let result = RiskEngine().annualizedVolatility(
            for: [second, first],
            frequency: .monthly,
            scope: .marketPricedAssets
        )

        #expect(result.orderedReturns == [first, second])
        #expect(result.frequency == .monthly)
        #expect(result.scope == .marketPricedAssets)
        #expect(result.sampleCount == 2)
        #expect(
            result.observationWindow
                == (try RiskObservationWindow(start: first.start, end: second.end))
        )
        #expect(result.formulaVersion == "annualized-volatility-v1")
        expectRiskClose(
            try requireRiskAvailable(result.annualizedVolatility),
            Decimal(string: "0.4898979485566356")!
        )
    }

    @Test("Volatility returns zero for equal observations")
    func volatilityZero() throws {
        let result = RiskEngine().annualizedVolatility(
            for: [
                try periodReturn(
                    "0.02",
                    start: riskDate(2026, 1, 1),
                    end: riskDate(2026, 2, 1)
                ),
                try periodReturn(
                    "0.02",
                    start: riskDate(2026, 2, 1),
                    end: riskDate(2026, 3, 1)
                )
            ],
            frequency: .monthly,
            scope: .wholePortfolioSynchronizedValuations
        )

        #expect(try requireRiskAvailable(result.annualizedVolatility) == .zero)
    }

    @Test("Weekly volatility applies the 52-period annualization factor")
    func weeklyVolatilityGolden() throws {
        let result = RiskEngine().annualizedVolatility(
            for: [
                try periodReturn(
                    "0.1",
                    start: riskDate(2026, 1, 1),
                    end: riskDate(2026, 1, 8)
                ),
                try periodReturn(
                    "-0.1",
                    start: riskDate(2026, 1, 8),
                    end: riskDate(2026, 1, 15)
                )
            ],
            frequency: .weekly,
            scope: .marketPricedAssets
        )

        expectRiskClose(
            try requireRiskAvailable(result.annualizedVolatility),
            Decimal(string: "1.019803902718557")!
        )
    }

    @Test("Volatility validates declared cadence and rejects intraday pseudo-samples")
    func volatilitySamplingContract() throws {
        let intraday = RiskEngine().annualizedVolatility(
            for: [
                try periodReturn(
                    "0.01",
                    start: riskDate(2026, 1, 1, hour: 1),
                    end: riskDate(2026, 1, 1, hour: 8)
                ),
                try periodReturn(
                    "0.02",
                    start: riskDate(2026, 1, 1, hour: 8),
                    end: riskDate(2026, 1, 1, hour: 16)
                )
            ],
            frequency: .tradingDaily,
            scope: .marketPricedAssets
        )
        #expect(
            try requireRiskUnavailable(intraday.annualizedVolatility)
                == .invalidSequence
        )

        let mislabeledMonthly = RiskEngine().annualizedVolatility(
            for: [
                try periodReturn(
                    "0.01",
                    start: riskDate(2026, 1, 1),
                    end: riskDate(2026, 1, 2)
                ),
                try periodReturn(
                    "0.02",
                    start: riskDate(2026, 1, 2),
                    end: riskDate(2026, 1, 3)
                )
            ],
            frequency: .monthly,
            scope: .marketPricedAssets
        )
        #expect(
            try requireRiskUnavailable(mislabeledMonthly.annualizedVolatility)
                == .invalidSequence
        )
    }

    @Test("Shifted sample variance preserves tiny dispersion around huge returns")
    func volatilityPrecisionBoundary() throws {
        let result = RiskEngine().annualizedVolatility(
            for: [
                try periodReturn(
                    "90000000000000000000000000000000000000",
                    start: riskDate(2026, 1, 1),
                    end: riskDate(2026, 2, 1)
                ),
                try periodReturn(
                    "89999999999999999999999999999999999999",
                    start: riskDate(2026, 2, 1),
                    end: riskDate(2026, 3, 1)
                )
            ],
            frequency: .monthly,
            scope: .marketPricedAssets
        )

        expectRiskClose(
            try requireRiskAvailable(result.annualizedVolatility),
            Decimal(string: "2.449489742783178")!
        )
    }

    @Test("Volatility exposes empty, insufficient and overlapping series")
    func volatilityUnavailable() throws {
        let first = try periodReturn(
            "0.01",
            start: riskDate(2026, 1, 1),
            end: riskDate(2026, 2, 2)
        )
        let overlapping = try periodReturn(
            "0.02",
            start: riskDate(2026, 2, 1),
            end: riskDate(2026, 3, 1)
        )
        let weeklySingle = try periodReturn(
            "0.01",
            start: riskDate(2026, 1, 1),
            end: riskDate(2026, 1, 8)
        )
        let engine = RiskEngine()

        #expect(
            try requireRiskUnavailable(
                engine.annualizedVolatility(
                    for: [],
                    frequency: .weekly,
                    scope: .marketPricedAssets
                ).annualizedVolatility
            ) == .emptyInput
        )
        #expect(
            try requireRiskUnavailable(
                engine.annualizedVolatility(
                    for: [weeklySingle],
                    frequency: .weekly,
                    scope: .marketPricedAssets
                ).annualizedVolatility
            ) == .insufficientSamples(required: 2, actual: 1)
        )
        #expect(
            try requireRiskUnavailable(
                engine.annualizedVolatility(
                    for: [overlapping, first],
                    frequency: .monthly,
                    scope: .marketPricedAssets
                ).annualizedVolatility
            ) == .invalidSequence
        )
    }

    @Test("Maximum drawdown records peak, trough and exact recovery")
    func drawdownGolden() throws {
        let observations = try [
            netValue("100", on: riskDate(2026, 1, 1)),
            netValue("120", on: riskDate(2026, 1, 2)),
            netValue("90", on: riskDate(2026, 1, 3)),
            netValue("110", on: riskDate(2026, 1, 4)),
            netValue("120", on: riskDate(2026, 1, 5))
        ]
        let result = RiskEngine().maximumDrawdown(
            for: observations.reversed(),
            scope: .wholePortfolioSynchronizedValuations
        )

        #expect(result.orderedObservations == observations)
        #expect(result.observationCount == 5)
        #expect(result.peak == observations[1])
        #expect(result.trough == observations[2])
        #expect(result.recoveryStatus == .recovered(on: observations[4].date))
        #expect(result.formulaVersion == "maximum-drawdown-v1")
        #expect(try requireRiskAvailable(result.maximumDrawdown) == Decimal(string: "0.25"))
    }

    @Test("Maximum drawdown distinguishes unrecovered and no-drawdown series")
    func drawdownStatuses() throws {
        let unrecoveredValues = try [
            netValue("100", on: riskDate(2026, 1, 1)),
            netValue("120", on: riskDate(2026, 1, 2)),
            netValue("90", on: riskDate(2026, 1, 3)),
            netValue("110", on: riskDate(2026, 1, 4))
        ]
        let unrecovered = RiskEngine().maximumDrawdown(
            for: unrecoveredValues,
            scope: .marketPricedAssets
        )
        #expect(
            unrecovered.recoveryStatus
                == .unrecovered(asOf: unrecoveredValues.last!.date)
        )

        let increasingValues = try [
            netValue("100", on: riskDate(2026, 2, 1)),
            netValue("110", on: riskDate(2026, 2, 2)),
            netValue("120", on: riskDate(2026, 2, 3))
        ]
        let increasing = RiskEngine().maximumDrawdown(
            for: increasingValues,
            scope: .marketPricedAssets
        )
        #expect(try requireRiskAvailable(increasing.maximumDrawdown) == .zero)
        #expect(increasing.peak == increasingValues[0])
        #expect(increasing.trough == increasingValues[0])
        #expect(increasing.recoveryStatus == .notApplicable)

        let repeatedMaximum = try [
            netValue("100", on: riskDate(2026, 3, 1)),
            netValue("80", on: riskDate(2026, 3, 2)),
            netValue("100", on: riskDate(2026, 3, 3)),
            netValue("80", on: riskDate(2026, 3, 4))
        ]
        let latest = RiskEngine().maximumDrawdown(
            for: repeatedMaximum,
            scope: .marketPricedAssets
        )
        #expect(latest.peak == repeatedMaximum[2])
        #expect(latest.trough == repeatedMaximum[3])
        #expect(latest.recoveryStatus == .unrecovered(asOf: repeatedMaximum[3].date))
    }

    @Test("Maximum drawdown handles total loss and rejects invalid series")
    func drawdownBoundaries() throws {
        let first = try netValue("100", on: riskDate(2026, 1, 1))
        let zero = try netValue("0", on: riskDate(2026, 1, 2))
        let totalLoss = RiskEngine().maximumDrawdown(
            for: [first, zero],
            scope: .marketPricedAssets
        )
        #expect(try requireRiskAvailable(totalLoss.maximumDrawdown) == Decimal(1))

        let zeroFirst = RiskEngine().maximumDrawdown(
            for: [
                try netValue("0", on: riskDate(2026, 2, 1)),
                try netValue("1", on: riskDate(2026, 2, 2))
            ],
            scope: .marketPricedAssets
        )
        #expect(
            try requireRiskUnavailable(zeroFirst.maximumDrawdown)
                == .nonPositiveInitialNetValue
        )

        let sameDay = RiskEngine().maximumDrawdown(
            for: [
                try netValue("100", on: riskDate(2026, 3, 1, hour: 1)),
                try netValue("99", on: riskDate(2026, 3, 1, hour: 20))
            ],
            scope: .marketPricedAssets
        )
        #expect(
            try requireRiskUnavailable(sameDay.maximumDrawdown)
                == .duplicateObservationDate(try riskDate(2026, 3, 1))
        )
    }

    @Test("Concentration computes deterministic weights, largest share and HHI")
    func concentrationGolden() throws {
        let exposures = try [
            exposure(id: firstID, "50"),
            exposure(id: secondID, "30"),
            exposure(id: thirdID, "20")
        ]
        let result = RiskEngine().concentration(for: exposures.reversed())

        #expect(result.orderedExposures == exposures)
        #expect(result.totalExposure == (try Money(100, currency: .usd)))
        #expect(result.positiveExposureCount == 3)
        #expect(result.largestExposureID == firstID)
        #expect(result.weights.map(\.share) == [0.5, 0.3, 0.2])
        #expect(try requireRiskAvailable(result.largestItemShare) == Decimal(string: "0.5"))
        #expect(try requireRiskAvailable(result.hhi) == Decimal(string: "0.38"))
        #expect(result.formulaVersion == "concentration-v1")
    }

    @Test("Concentration handles a single exposure and deterministic ties")
    func concentrationSingleAndTie() throws {
        let single = RiskEngine().concentration(for: [try exposure(id: secondID, "10")])
        #expect(try requireRiskAvailable(single.largestItemShare) == Decimal(1))
        #expect(try requireRiskAvailable(single.hhi) == Decimal(1))

        let tie = RiskEngine().concentration(for: [
            try exposure(id: secondID, "1"),
            try exposure(id: firstID, "1")
        ])
        #expect(tie.orderedExposures.map(\.id) == [firstID, secondID])
        #expect(tie.weights.map(\.exposureID) == [firstID, secondID])
        #expect(tie.largestExposureID == firstID)

        let withZero = RiskEngine().concentration(for: [
            try exposure(id: secondID, "0"),
            try exposure(id: firstID, "10")
        ])
        #expect(withZero.positiveExposureCount == 1)
        #expect(withZero.weights.map(\.share) == [1, 0])
        #expect(try requireRiskAvailable(withZero.hhi) == Decimal(1))
    }

    @Test("Concentration exposes empty, zero, mixed-currency and duplicate inputs")
    func concentrationUnavailable() throws {
        let engine = RiskEngine()
        #expect(try requireRiskUnavailable(engine.concentration(for: []).hhi) == .emptyInput)

        let zero = engine.concentration(for: [
            try exposure(id: firstID, "0"),
            try exposure(id: secondID, "0")
        ])
        #expect(try requireRiskUnavailable(zero.hhi) == .zeroTotalExposure)
        #expect(
            try requireRiskUnavailable(zero.largestItemShare)
                == .zeroTotalExposure
        )

        let mixedInput = [
            try exposure(id: secondID, "1", currency: .usd),
            try exposure(id: firstID, "1", currency: .cny)
        ]
        let mixed = engine.concentration(for: mixedInput)
        #expect(mixed == engine.concentration(for: mixedInput.reversed()))
        #expect(
            try requireRiskUnavailable(mixed.hhi)
                == .currencyMismatch(expected: .cny, actual: .usd)
        )
        #expect(
            try requireRiskUnavailable(mixed.largestItemShare)
                == .currencyMismatch(expected: .cny, actual: .usd)
        )

        let duplicate = engine.concentration(for: [
            try exposure(id: firstID, "1"),
            try exposure(id: firstID, "2")
        ])
        #expect(
            try requireRiskUnavailable(duplicate.hhi)
                == .duplicateExposureID(firstID)
        )
        #expect(
            try requireRiskUnavailable(duplicate.largestItemShare)
                == .duplicateExposureID(firstID)
        )
    }

    @Test("Risk inputs and all derived results round-trip through Codable")
    func codableRoundTrips() throws {
        let returns = try [
            periodReturn(
                "0.1",
                start: riskDate(2026, 1, 1),
                end: riskDate(2026, 2, 1)
            ),
            periodReturn(
                "-0.1",
                start: riskDate(2026, 2, 1),
                end: riskDate(2026, 3, 1)
            )
        ]
        let values = try [
            netValue("100", on: riskDate(2026, 1, 1)),
            netValue("80", on: riskDate(2026, 1, 2))
        ]
        let exposures = try [
            exposure(id: firstID, "60"),
            exposure(id: secondID, "40")
        ]
        let volatility = RiskEngine().annualizedVolatility(
            for: returns,
            frequency: .monthly,
            scope: .marketPricedAssets
        )
        let drawdown = RiskEngine().maximumDrawdown(
            for: values,
            scope: .marketPricedAssets
        )
        let concentration = RiskEngine().concentration(for: exposures)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        #expect(
            try decoder.decode(PeriodReturnObservation.self, from: encoder.encode(returns[0]))
                == returns[0]
        )
        #expect(
            try decoder.decode(
                PortfolioNetValueObservation.self,
                from: encoder.encode(values[0])
            ) == values[0]
        )
        #expect(
            try decoder.decode(ConcentrationExposure.self, from: encoder.encode(exposures[0]))
                == exposures[0]
        )
        #expect(
            try decoder.decode(
                AnnualizedVolatilityResult.self,
                from: encoder.encode(volatility)
            ) == volatility
        )
        #expect(
            try decoder.decode(MaximumDrawdownResult.self, from: encoder.encode(drawdown))
                == drawdown
        )
        #expect(
            try decoder.decode(ConcentrationResult.self, from: encoder.encode(concentration))
                == concentration
        )
    }

    @Test("Volatility decoding rejects formula, count, window and value tampering")
    func volatilityRejectsTampering() throws {
        let volatility = RiskEngine().annualizedVolatility(
            for: [
                try periodReturn(
                    "0.1",
                    start: riskDate(2026, 1, 1),
                    end: riskDate(2026, 2, 1)
                ),
                try periodReturn(
                    "-0.1",
                    start: riskDate(2026, 2, 1),
                    end: riskDate(2026, 3, 1)
                )
            ],
            frequency: .monthly,
            scope: .marketPricedAssets
        )
        let original = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(volatility))
                as? [String: Any]
        )
        var mutations: [[String: Any]] = []

        var formula = original
        formula["formulaVersion"] = "tampered"
        mutations.append(formula)

        var count = original
        count["sampleCount"] = 99
        mutations.append(count)

        var window = original
        var changedWindow = try #require(window["observationWindow"] as? [String: Any])
        let encodedEnd = try #require(changedWindow["end"] as? NSNumber)
        changedWindow["end"] = encodedEnd.doubleValue + 86_400
        window["observationWindow"] = changedWindow
        mutations.append(window)

        var value = original
        var changedValue = try #require(
            value["annualizedVolatility"] as? [String: Any]
        )
        changedValue["value"] = 0.99
        value["annualizedVolatility"] = changedValue
        mutations.append(value)

        for mutation in mutations {
            let corrupted = try JSONSerialization.data(withJSONObject: mutation)
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(AnnualizedVolatilityResult.self, from: corrupted)
            }
        }
    }

    @Test("Drawdown decoding rejects value, peak and recovery tampering")
    func drawdownRejectsTampering() throws {
        let result = RiskEngine().maximumDrawdown(
            for: [
                try netValue("100", on: riskDate(2026, 1, 1)),
                try netValue("80", on: riskDate(2026, 1, 2)),
                try netValue("100", on: riskDate(2026, 1, 3))
            ],
            scope: .marketPricedAssets
        )
        let original = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(result))
                as? [String: Any]
        )
        var mutations: [[String: Any]] = []

        var value = original
        var changedValue = try #require(value["maximumDrawdown"] as? [String: Any])
        changedValue["value"] = 0.5
        value["maximumDrawdown"] = changedValue
        mutations.append(value)

        var peak = original
        var changedPeak = try #require(peak["peak"] as? [String: Any])
        changedPeak["netValue"] = 999
        peak["peak"] = changedPeak
        mutations.append(peak)

        var recovery = original
        recovery["recoveryStatus"] = ["kind": "notApplicable"]
        mutations.append(recovery)

        for mutation in mutations {
            let corrupted = try JSONSerialization.data(withJSONObject: mutation)
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(MaximumDrawdownResult.self, from: corrupted)
            }
        }
    }

    @Test("Concentration decoding rejects totals, weights and metric tampering")
    func concentrationRejectsTampering() throws {
        let result = RiskEngine().concentration(for: [
            try exposure(id: firstID, "60"),
            try exposure(id: secondID, "40")
        ])
        let original = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(result))
                as? [String: Any]
        )
        var mutations: [[String: Any]] = []

        var total = original
        var changedTotal = try #require(total["totalExposure"] as? [String: Any])
        changedTotal["amount"] = 999
        total["totalExposure"] = changedTotal
        mutations.append(total)

        var weights = original
        var changedWeights = try #require(weights["weights"] as? [[String: Any]])
        changedWeights[0]["share"] = 0.9
        weights["weights"] = changedWeights
        mutations.append(weights)

        var largest = original
        var changedLargest = try #require(
            largest["largestItemShare"] as? [String: Any]
        )
        changedLargest["value"] = 0.9
        largest["largestItemShare"] = changedLargest
        mutations.append(largest)

        var hhi = original
        var changedHHI = try #require(hhi["hhi"] as? [String: Any])
        changedHHI["value"] = 0.9
        hhi["hhi"] = changedHHI
        mutations.append(hhi)

        for mutation in mutations {
            let corrupted = try JSONSerialization.data(withJSONObject: mutation)
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(ConcentrationResult.self, from: corrupted)
            }
        }
    }

    @Test("Risk Codable rejects non-finite, negative and impossible mismatch states")
    func riskValueRejectsInvalidStates() throws {
        #expect(throws: (any Error).self) {
            try JSONEncoder().encode(RiskValue.available(.nan))
        }
        #expect(throws: (any Error).self) {
            try JSONEncoder().encode(RiskValue.available(Decimal(-1)))
        }
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                RiskValue.self,
                from: Data(#"{"kind":"available","value":-1}"#.utf8)
            )
        }
        #expect(throws: (any Error).self) {
            try JSONEncoder().encode(
                RiskUnavailableReason.currencyMismatch(expected: .usd, actual: .usd)
            )
        }
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                RiskUnavailableReason.self,
                from: Data(
                    #"{"kind":"currencyMismatch","expectedCurrency":"USD","actualCurrency":"USD"}"#.utf8
                )
            )
        }
    }
}

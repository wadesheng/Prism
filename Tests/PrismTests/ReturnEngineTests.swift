import Foundation
import Testing
@testable import Prism

private func returnDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func returnMoney(_ value: String, currency: Currency = .usd) throws -> Money {
    try Money(returnDecimal(value), currency: currency)
}

private func returnDate(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return try #require(calendar.date(from: DateComponents(year: year, month: month, day: day)))
}

private func returnPeriod(
    start: Date,
    end: Date,
    opening: String,
    closing: String,
    flow: String = "0",
    currency: Currency = .usd
) throws -> ReturnSubperiod {
    try ReturnSubperiod(
        start: start,
        end: end,
        openingValue: returnMoney(opening, currency: currency),
        closingValue: returnMoney(closing, currency: currency),
        netExternalCashFlow: returnMoney(flow, currency: currency)
    )
}

private func datedFlow(
    _ amount: String,
    on date: Date,
    currency: Currency = .usd
) throws -> DatedCashFlow {
    try DatedCashFlow(date: date, amount: returnMoney(amount, currency: currency))
}

private func requireAvailable(_ value: ReturnValue) throws -> Decimal {
    guard case let .available(rate) = value else {
        Issue.record("Expected an available return value")
        return .nan
    }
    return rate
}

private func requireUnavailable(_ value: ReturnValue) throws -> ReturnUnavailableReason {
    guard case let .unavailable(reason) = value else {
        Issue.record("Expected an unavailable return value")
        return .nonFiniteCalculation
    }
    return reason
}

private func expectClose(
    _ actual: Decimal,
    _ expected: Decimal,
    tolerance: Decimal = Decimal(string: "0.00000001")!
) {
    let difference = actual >= expected ? actual - expected : expected - actual
    #expect(difference <= tolerance)
}

@Suite("Return engine")
struct ReturnEngineTests {
    @Test("Return subperiod validates its interval, values, currencies and business dates")
    func subperiodValidation() throws {
        let start = try returnDate(2026, 1, 1)
        let end = try returnDate(2026, 1, 2)

        #expect(throws: ReturnSubperiodError.invalidInterval) {
            try returnPeriod(start: start, end: start, opening: "100", closing: "100")
        }
        #expect(throws: ReturnSubperiodError.invalidOpeningValue) {
            try returnPeriod(start: start, end: end, opening: "0", closing: "100")
        }
        #expect(throws: ReturnSubperiodError.invalidClosingValue) {
            try returnPeriod(start: start, end: end, opening: "100", closing: "-1")
        }
        #expect(throws: ReturnSubperiodError.invalidStart) {
            try returnPeriod(
                start: Date(timeIntervalSinceReferenceDate: .nan),
                end: end,
                opening: "100",
                closing: "100"
            )
        }
        #expect(throws: ReturnSubperiodError.currencyMismatch(expected: .usd, actual: .cny)) {
            try ReturnSubperiod(
                start: start,
                end: end,
                openingValue: returnMoney("100"),
                closingValue: returnMoney("100"),
                netExternalCashFlow: returnMoney("0", currency: .cny)
            )
        }
    }

    @Test("TWR returns ten percent for a no-flow subperiod")
    func timeWeightedNoFlowGolden() throws {
        let result = ReturnEngine().timeWeightedReturn(for: [
            try returnPeriod(
                start: returnDate(2026, 1, 1),
                end: returnDate(2026, 2, 1),
                opening: "100",
                closing: "110"
            )
        ])

        #expect(result.currency == .usd)
        #expect(result.formulaVersion == "time-weighted-return-v1")
        #expect(try requireAvailable(result.combinedReturn) == Decimal(string: "0.1"))
        #expect(result.periodResults.count == 1)
        #expect(result.periodResults[0].returnRate == Decimal(string: "0.1"))
    }

    @Test("TWR removes net external cash flow")
    func timeWeightedCashFlowGolden() throws {
        let result = ReturnEngine().timeWeightedReturn(for: [
            try returnPeriod(
                start: returnDate(2026, 1, 1),
                end: returnDate(2026, 2, 1),
                opening: "100",
                closing: "160",
                flow: "50"
            )
        ])

        #expect(try requireAvailable(result.combinedReturn) == Decimal(string: "0.1"))
    }

    @Test("TWR stably sorts and geometrically links subperiods")
    func timeWeightedSortsAndLinks() throws {
        let first = try returnPeriod(
            start: returnDate(2026, 1, 1),
            end: returnDate(2026, 2, 1),
            opening: "100",
            closing: "110"
        )
        let second = try returnPeriod(
            start: returnDate(2026, 2, 1),
            end: returnDate(2026, 3, 1),
            opening: "110",
            closing: "99"
        )

        let result = ReturnEngine().timeWeightedReturn(for: [second, first])

        #expect(result.orderedPeriods == [first, second])
        #expect(try requireAvailable(result.combinedReturn) == Decimal(string: "-0.01"))
    }

    @Test("TWR rejects overlap and empty input with typed unavailable values")
    func timeWeightedRejectsInvalidSequences() throws {
        let first = try returnPeriod(
            start: returnDate(2026, 1, 1),
            end: returnDate(2026, 2, 2),
            opening: "100",
            closing: "101"
        )
        let overlapping = try returnPeriod(
            start: returnDate(2026, 2, 1),
            end: returnDate(2026, 3, 1),
            opening: "101",
            closing: "102"
        )

        #expect(try requireUnavailable(ReturnEngine().timeWeightedReturn(for: []).combinedReturn) == .emptyInput)
        #expect(
            try requireUnavailable(
                ReturnEngine().timeWeightedReturn(for: [overlapping, first]).combinedReturn
            ) == .invalidSequence
        )
    }

    @Test("Dated cash flow validates its business date")
    func datedCashFlowValidation() throws {
        #expect(throws: DatedCashFlowError.invalidDate) {
            try datedFlow("1", on: Date(timeIntervalSinceReferenceDate: .infinity))
        }
    }

    @Test("XIRR returns ten percent over a 365-day year")
    func xirrAnnualGolden() throws {
        let result = ReturnEngine().moneyWeightedReturn(for: [
            try datedFlow("-1000", on: returnDate(2021, 1, 1)),
            try datedFlow("1100", on: returnDate(2022, 1, 1))
        ])

        #expect(result.currency == .usd)
        #expect(result.formulaVersion == "money-weighted-return-v1")
        expectClose(try requireAvailable(result.rate), Decimal(string: "0.1")!)
        #expect(result.iterations > 0)
        #expect(result.residual != nil)
    }

    @Test("XIRR rejects missing signs and an all-same-date timeline")
    func xirrRejectsInvalidInputs() throws {
        let first = try returnDate(2021, 1, 1)
        let later = try returnDate(2022, 1, 1)

        #expect(
            try requireUnavailable(
                ReturnEngine().moneyWeightedReturn(for: [
                    datedFlow("100", on: first),
                    datedFlow("200", on: later)
                ]).rate
            ) == .missingNegativeCashFlow
        )
        #expect(
            try requireUnavailable(
                ReturnEngine().moneyWeightedReturn(for: [
                    datedFlow("-100", on: first),
                    datedFlow("110", on: first)
                ]).rate
            ) == .invalidTimeline
        )
    }

    @Test("XIRR aggregates duplicate dates and is independent of input order")
    func xirrAggregatesAndSorts() throws {
        let start = try returnDate(2021, 1, 1)
        let end = try returnDate(2022, 1, 1)
        let flows = try [
            datedFlow("-600", on: start),
            datedFlow("1100", on: end),
            datedFlow("-400", on: start)
        ]

        let forward = ReturnEngine().moneyWeightedReturn(for: flows)
        let reverse = ReturnEngine().moneyWeightedReturn(for: flows.reversed())

        #expect(forward == reverse)
        #expect(forward.orderedCashFlows.count == 2)
        expectClose(try requireAvailable(forward.rate), Decimal(string: "0.1")!)
    }

    @Test("Return boundaries preserve exact withdrawal and total-loss semantics")
    func timeWeightedBoundaryCases() throws {
        let start = try returnDate(2026, 1, 1)
        let end = try returnDate(2026, 2, 1)

        let withdrawal = ReturnEngine().timeWeightedReturn(for: [
            try returnPeriod(
                start: start,
                end: end,
                opening: "100",
                closing: "50",
                flow: "-50"
            )
        ])
        let totalLoss = ReturnEngine().timeWeightedReturn(for: [
            try returnPeriod(start: start, end: end, opening: "100", closing: "0")
        ])

        #expect(try requireAvailable(withdrawal.combinedReturn) == .zero)
        #expect(try requireAvailable(totalLoss.combinedReturn) == Decimal(-1))
        #expect(throws: ReturnSubperiodError.invalidEnd) {
            try returnPeriod(
                start: start,
                end: Date(timeIntervalSinceReferenceDate: .infinity),
                opening: "100",
                closing: "100"
            )
        }
        #expect(throws: ReturnSubperiodError.currencyMismatch(expected: .usd, actual: .hkd)) {
            try ReturnSubperiod(
                start: start,
                end: end,
                openingValue: returnMoney("100"),
                closingValue: returnMoney("100", currency: .hkd),
                netExternalCashFlow: returnMoney("0")
            )
        }
    }

    @Test("XIRR reports empty, missing-positive and negative-return cases explicitly")
    func xirrBoundaryCases() throws {
        let start = try returnDate(2021, 1, 1)
        let end = try returnDate(2022, 1, 1)

        #expect(
            try requireUnavailable(ReturnEngine().moneyWeightedReturn(for: []).rate)
                == .emptyInput
        )
        #expect(
            try requireUnavailable(
                ReturnEngine().moneyWeightedReturn(for: [
                    datedFlow("-100", on: start),
                    datedFlow("-50", on: end)
                ]).rate
            ) == .missingPositiveCashFlow
        )

        let negativeReturn = ReturnEngine().moneyWeightedReturn(for: [
            try datedFlow("-1000", on: start),
            try datedFlow("500", on: end)
        ])
        expectClose(try requireAvailable(negativeReturn.rate), Decimal(string: "-0.5")!)
    }

    @Test("Return inputs and derived results round-trip through Codable")
    func codableRoundTrips() throws {
        let period = try returnPeriod(
            start: returnDate(2026, 1, 1),
            end: returnDate(2026, 2, 1),
            opening: "100",
            closing: "110"
        )
        let flow = try datedFlow("-100", on: returnDate(2026, 1, 1))
        let twr = ReturnEngine().timeWeightedReturn(for: [period])
        let xirr = ReturnEngine().moneyWeightedReturn(for: [
            flow,
            try datedFlow("110", on: returnDate(2027, 1, 1))
        ])
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        #expect(try decoder.decode(ReturnSubperiod.self, from: encoder.encode(period)) == period)
        #expect(try decoder.decode(DatedCashFlow.self, from: encoder.encode(flow)) == flow)
        #expect(
            try decoder.decode(TimeWeightedReturnResult.self, from: encoder.encode(twr)) == twr
        )
        #expect(
            try decoder.decode(MoneyWeightedReturnResult.self, from: encoder.encode(xirr)) == xirr
        )
    }

    @Test("Derived return decoding rejects formula and value tampering")
    func decodingRejectsTampering() throws {
        let result = ReturnEngine().timeWeightedReturn(for: [
            try returnPeriod(
                start: returnDate(2026, 1, 1),
                end: returnDate(2026, 2, 1),
                opening: "100",
                closing: "110"
            )
        ])
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        var formulaObject = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(result)) as? [String: Any]
        )
        formulaObject["formulaVersion"] = "tampered-formula"
        let tamperedFormula = try JSONSerialization.data(withJSONObject: formulaObject)
        #expect(throws: (any Error).self) {
            try decoder.decode(TimeWeightedReturnResult.self, from: tamperedFormula)
        }

        var valueObject = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(result)) as? [String: Any]
        )
        var combined = try #require(valueObject["combinedReturn"] as? [String: Any])
        combined["value"] = 0.99
        valueObject["combinedReturn"] = combined
        let tamperedValue = try JSONSerialization.data(withJSONObject: valueObject)
        #expect(throws: (any Error).self) {
            try decoder.decode(TimeWeightedReturnResult.self, from: tamperedValue)
        }
    }

    @Test("Available return values reject non-finite Decimal payloads when encoding")
    func availableReturnRejectsNaN() {
        #expect(throws: (any Error).self) {
            try JSONEncoder().encode(ReturnValue.available(.nan))
        }
    }

    @Test("Mixed-currency XIRR errors are canonical and Codable regardless of input order")
    func xirrCurrencyMismatchIsDeterministic() throws {
        let earlierCNY = try datedFlow(
            "-100",
            on: returnDate(2021, 1, 1),
            currency: .cny
        )
        let laterUSD = try datedFlow(
            "110",
            on: returnDate(2022, 1, 1),
            currency: .usd
        )
        let forward = ReturnEngine().moneyWeightedReturn(for: [laterUSD, earlierCNY])
        let reverse = ReturnEngine().moneyWeightedReturn(for: [earlierCNY, laterUSD])

        #expect(forward == reverse)
        #expect(forward.currency == .cny)
        #expect(
            try requireUnavailable(forward.rate)
                == .currencyMismatch(expected: .cny, actual: .usd)
        )
        let encoded = try JSONEncoder().encode(forward)
        #expect(try JSONDecoder().decode(MoneyWeightedReturnResult.self, from: encoded) == forward)
    }

    @Test("XIRR distinguishes an ambiguous multi-root cash-flow series from no solution")
    func xirrRejectsMultipleSolutions() throws {
        let result = ReturnEngine().moneyWeightedReturn(for: [
            try datedFlow("-100", on: returnDate(2020, 1, 1)),
            try datedFlow("230", on: returnDate(2020, 12, 31)),
            try datedFlow("-132", on: returnDate(2021, 12, 31))
        ])

        #expect(try requireUnavailable(result.rate) == .ambiguousSolution)
    }

    @Test("XIRR treats multiple sign changes as ambiguous even when roots are very close")
    func xirrRejectsCloselySpacedMultipleSolutions() throws {
        let result = ReturnEngine().moneyWeightedReturn(for: [
            try datedFlow("-10000", on: returnDate(2020, 1, 1)),
            try datedFlow("22470", on: returnDate(2020, 12, 31)),
            try datedFlow("-12622.52", on: returnDate(2021, 12, 31))
        ])

        #expect(try requireUnavailable(result.rate) == .ambiguousSolution)
    }

    @Test("XIRR remains finite over a century when the exact return is zero")
    func xirrCenturySpanZeroReturn() throws {
        let result = ReturnEngine().moneyWeightedReturn(for: [
            try datedFlow("-100", on: returnDate(1900, 1, 1)),
            try datedFlow("100", on: returnDate(2000, 1, 1))
        ])

        expectClose(try requireAvailable(result.rate), .zero, tolerance: Decimal(string: "0.0000000001")!)
        #expect(result.residual != nil)
    }

    @Test("A standalone period result rejects a tampered derived rate")
    func periodResultRejectsTampering() throws {
        let result = ReturnEngine().timeWeightedReturn(for: [
            try returnPeriod(
                start: returnDate(2026, 1, 1),
                end: returnDate(2026, 2, 1),
                opening: "100",
                closing: "110"
            )
        ])
        let periodResult = try #require(result.periodResults.first)
        let encodedPeriodResult = try JSONEncoder().encode(periodResult)
        var object = try #require(
            JSONSerialization.jsonObject(with: encodedPeriodResult) as? [String: Any]
        )
        object["returnRate"] = 0.99
        let corrupted = try JSONSerialization.data(withJSONObject: object)

        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(TimeWeightedPeriodResult.self, from: corrupted)
        }
    }

    @Test("Long TWR chains retain a finite Decimal result after precision rounding")
    func timeWeightedLongChain() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let base = try returnDate(2026, 1, 1)
        let periods = try (0..<60).map { offset in
            try returnPeriod(
                start: #require(calendar.date(byAdding: .day, value: offset, to: base)),
                end: #require(calendar.date(byAdding: .day, value: offset + 1, to: base)),
                opening: "100",
                closing: "101"
            )
        }

        let result = ReturnEngine().timeWeightedReturn(for: periods)
        expectClose(
            try requireAvailable(result.combinedReturn),
            Decimal(string: "0.8166966985640903")!,
            tolerance: Decimal(string: "0.000000000001")!
        )
    }

    @Test("XIRR result decoding rejects every derived-field tamper")
    func xirrResultRejectsTampering() throws {
        let result = ReturnEngine().moneyWeightedReturn(for: [
            try datedFlow("-100", on: returnDate(2021, 1, 1)),
            try datedFlow("110", on: returnDate(2022, 1, 1))
        ])
        let encoded = try JSONEncoder().encode(result)
        let original = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        var mutations: [[String: Any]] = []

        var formula = original
        formula["formulaVersion"] = "tampered"
        mutations.append(formula)

        var iterations = original
        iterations["iterations"] = 999
        mutations.append(iterations)

        var residual = original
        residual["residual"] = 0.5
        mutations.append(residual)

        var rate = original
        var rateValue = try #require(rate["rate"] as? [String: Any])
        rateValue["value"] = 0.99
        rate["rate"] = rateValue
        mutations.append(rate)

        for mutation in mutations {
            let corrupted = try JSONSerialization.data(withJSONObject: mutation)
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(MoneyWeightedReturnResult.self, from: corrupted)
            }
        }
    }
}

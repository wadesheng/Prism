import Foundation
import Testing
@testable import Prism

@Suite("Liability workspace presentation")
struct LiabilityWorkspacePresentationTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_720_000_000)

    @Test("Summary uses the existing Liability total and selects the first row")
    func summaryAndInitialSelection() throws {
        let mortgage = try makeLiability(
            name: "房贷",
            amount: 100,
            currency: .cny
        )
        let card = try makeLiability(
            name: "美元信用卡",
            amount: 20,
            currency: .usd
        )
        let archived = try makeLiability(
            name: "历史贷款",
            amount: 999,
            currency: .cny,
            isArchived: true
        )
        let snapshot = try makeSnapshot(
            liabilities: [mortgage, card, archived],
            rates: [
                try ExchangeRate(
                    base: .usd,
                    quote: .cny,
                    rate: 7,
                    asOf: referenceDate,
                    source: "fixture"
                )
            ]
        )
        let presenter = LiabilityWorkspacePresenter()

        let presentation = presenter.present(snapshot, query: "")

        #expect(presentation.visibleLiabilities.map(\.id) == [mortgage.id, card.id])
        #expect(presentation.summary.activeLiabilityCount == 2)
        #expect(presentation.summary.total == .available(
            try Money(240, currency: .cny)
        ))
        #expect(presenter.reconciledSelection(
            current: nil,
            visibleLiabilities: presentation.visibleLiabilities
        ) == mortgage.id)
    }

    @Test("Missing Liability FX keeps rows visible and makes the total unavailable")
    func missingExchangeRate() throws {
        let local = try makeLiability(
            name: "本地贷款",
            amount: 100,
            currency: .cny
        )
        let foreign = try makeLiability(
            name: "港币贷款",
            amount: 50,
            currency: .hkd
        )
        let snapshot = try makeSnapshot(
            liabilities: [local, foreign],
            rates: []
        )

        let presentation = LiabilityWorkspacePresenter().present(snapshot, query: "")

        #expect(presentation.visibleLiabilities.map(\.id) == [local.id, foreign.id])
        #expect(presentation.summary.activeLiabilityCount == 2)
        #expect(presentation.summary.total == .unavailable)
        #expect(presentation.summary.missingExchangeRateCount == 1)
    }

    @Test("Search and revisions repair Liability selection deterministically")
    func selectionRepair() throws {
        let mortgage = try makeLiability(
            name: "住房专项贷款",
            amount: 100,
            currency: .cny
        )
        let card = try makeLiability(
            name: "信用卡",
            amount: 20,
            currency: .cny
        )
        let presenter = LiabilityWorkspacePresenter()
        let snapshot = try makeSnapshot(liabilities: [mortgage, card], rates: [])

        let all = presenter.present(snapshot, query: "").visibleLiabilities
        #expect(presenter.reconciledSelection(
            current: card.id,
            visibleLiabilities: all
        ) == card.id)

        let filtered = presenter.present(snapshot, query: "专项").visibleLiabilities
        #expect(presenter.reconciledSelection(
            current: card.id,
            visibleLiabilities: filtered
        ) == mortgage.id)

        let archivedMortgage = try makeLiability(
            id: mortgage.id,
            name: mortgage.name,
            amount: 100,
            currency: .cny,
            isArchived: true
        )
        let revised = try makeSnapshot(
            liabilities: [archivedMortgage, card],
            rates: []
        )
        let revisedRows = presenter.present(revised, query: "").visibleLiabilities
        #expect(presenter.reconciledSelection(
            current: mortgage.id,
            visibleLiabilities: revisedRows
        ) == card.id)

        #expect(presenter.reconciledSelection(
            current: card.id,
            visibleLiabilities: []
        ) == nil)
    }

    @Test("Typed Liability targets reveal stable identities without ghost selections")
    func targetResolution() throws {
        let active = try makeLiability(
            name: "房屋贷款",
            amount: 100,
            currency: .cny
        )
        let archived = try makeLiability(
            name: "历史贷款",
            amount: 50,
            currency: .cny,
            isArchived: true
        )
        let snapshot = try makeSnapshot(
            liabilities: [active, archived],
            rates: []
        )
        let presenter = LiabilityWorkspacePresenter()

        let revealed = presenter.resolveTarget(
            id: active.id,
            in: snapshot,
            currentQuery: "信用卡"
        )
        #expect(revealed.query == active.name)
        #expect(revealed.selectedID == active.id)
        #expect(revealed.outcome == .selected(
            mode: .liabilities,
            id: active.id,
            name: active.name
        ))

        let archivedFallback = presenter.resolveTarget(
            id: archived.id,
            in: snapshot,
            currentQuery: ""
        )
        #expect(archivedFallback.selectedID == active.id)
        #expect(archivedFallback.outcome == .unavailable(
            mode: .liabilities,
            reason: .archived(name: archived.name)
        ))
    }

    private func makeLiability(
        id: UUID = UUID(),
        name: String,
        amount: Decimal,
        currency: Currency,
        isArchived: Bool = false
    ) throws -> Liability {
        try Liability(
            id: id,
            name: name,
            kind: .mortgage,
            balance: Money(amount, currency: currency),
            annualInterestRate: Decimal(string: "0.03")!,
            isArchived: isArchived
        )
    }

    private func makeSnapshot(
        liabilities: [Liability],
        rates: [ExchangeRate]
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(liabilities: liabilities),
            exchangeRateBook: ExchangeRateBook(
                rates: rates,
                snapshotDate: referenceDate
            ),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: referenceDate
        )
    }
}

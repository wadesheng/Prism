import Foundation
import Testing
@testable import Prism

@Suite("AssetEditorDraftTests")
struct AssetEditorDraftTests {
    @Test("Editor layout parameters keep minimum, ideal, and maximum heights ordered")
    func editorLayoutParameterOrdering() {
        #expect(AssetEditorLayout.width == 540)
        #expect(AssetEditorLayout.minimumHeight <= AssetEditorLayout.idealHeight)
        #expect(AssetEditorLayout.idealHeight <= AssetEditorLayout.maximumHeight)
    }

    @Test("New drafts default to manual valuation evidence")
    func newValuationEvidenceDefaults() {
        let draft = AssetEditorDraft()

        #expect(draft.valuationMethod == .manual)
        #expect(draft.valuationSource == "手动录入")
        #expect(draft.valuationNote.isEmpty)
        #expect(draft.reviewCadence == nil)
    }

    @Test("Unassigned assets carry an optional advanced review cadence without requiring an account")
    func unassignedAdvancedCadence() throws {
        var draft = AssetEditorDraft()
        draft.name = "未归属黄金"
        draft.category = .other
        draft.currentValue = "20000"
        draft.reviewCadence = .annual

        let unassigned = try draft.build()
        #expect(unassigned.asset.accountID == nil)
        #expect(
            unassigned.reviewCadence
                == .annual
        )

        draft.accountID = UUID()
        let assigned = try draft.build()
        #expect(
            assigned.reviewCadence == nil
        )
    }

    @Test("Asset, valuation, and advanced cadence save atomically for an unassigned asset")
    @MainActor
    func advancedCadenceStoreSave() async throws {
        let now = Date(
            timeIntervalSinceReferenceDate:
                1_000
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: now
                ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now
        )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: initial
                )
        )
        await store.load()
        var draft = AssetEditorDraft()
        draft.name = "未归属定期存款"
        draft.category = .deposit
        draft.currentValue = "10000"
        draft.reviewCadence = .monthly
        let result = try draft.build()

        await store.addAsset(
            result.asset,
            initialValuation:
                result.valuation,
            reviewCadence:
                result.reviewCadence
        )

        let saved = try #require(
            store.snapshot
        )
        #expect(saved.revision == 1)
        #expect(
            saved.portfolio.assets
                == [result.asset]
        )
        #expect(
            saved.portfolio.valuations
                == [result.valuation]
        )
        #expect(
            saved.reviewCadence(
                for: result.asset
            ) == .monthly
        )
    }

    @Test("Editing round-trips every advanced value even when disclosure state is not part of the draft")
    func advancedValuesRoundTrip() throws {
        let maturity = try FinancialDate(
            year: 2030,
            month: 6,
            day: 30
        )
        let identifier =
            try InstrumentIdentifier(
                venue: .nasdaq,
                symbol: "BND"
            )
        let asset = try Asset(
            name: "债券基金",
            category: .bond,
            market: .unitedStates,
            currency: .usd,
            liquidity: .medium,
            instrumentIdentifier: identifier,
            quantity: 12,
            costBasis: Money(
                900,
                currency: .usd
            ),
            maturityDate: maturity
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(
                1_000,
                currency: .usd
            ),
            asOf: Date(
                timeIntervalSinceReferenceDate:
                    900
            ),
            source: "券商月结单",
            method: .marketPrice,
            note: "高级字段回填"
        )
        var draft = AssetEditorDraft(
            asset: asset,
            valuation: valuation
        )
        draft.reviewCadence = .quarterly

        let rebuilt = try draft.build()
        #expect(
            rebuilt.asset
                .instrumentIdentifier
                == identifier
        )
        #expect(
            rebuilt.asset.costBasis
                == asset.costBasis
        )
        #expect(
            rebuilt.asset.quantity
                == asset.quantity
        )
        #expect(
            rebuilt.asset.maturityDate
                == maturity
        )
        #expect(
            rebuilt.valuation.note
                == valuation.note
        )
        #expect(
            rebuilt.reviewCadence
                == .quarterly
        )
    }

    @Test("New drafts build distinct asset and valuation identifiers")
    func newDraftIdentifiers() throws {
        var first = AssetEditorDraft()
        first.name = "现金一"
        first.currentValue = "100"
        var second = AssetEditorDraft()
        second.name = "现金二"
        second.currentValue = "200"

        let firstResult = try first.build()
        let secondResult = try second.build()

        #expect(firstResult.asset.id != secondResult.asset.id)
        #expect(firstResult.valuation.id != secondResult.valuation.id)
    }

    @Test("Draft builds a currency-consistent asset and valuation without Double")
    func builds() throws {
        var draft = AssetEditorDraft()
        draft.name = "沪深300"
        draft.category = .fund
        draft.market = .mainlandChina
        draft.currency = .cny
        draft.liquidity = .medium
        draft.currentValue = "12345.67"
        draft.costBasis = "10000"
        draft.quantity = "12.5"
        draft.valuationDate = Date(timeIntervalSinceReferenceDate: 123)
        draft.tradingVenue = .shanghai
        draft.instrumentSymbol = "510300"

        let result = try draft.build()
        let expectedCost = try Money(10_000, currency: .cny)
        let expectedValue = try Money(12_345.67, currency: .cny)

        #expect(result.asset.name == "沪深300")
        #expect(result.asset.quantity == Decimal(string: "12.5"))
        #expect(result.asset.costBasis == expectedCost)
        #expect(
            result.asset.instrumentIdentifier
                == (try InstrumentIdentifier(venue: .shanghai, symbol: "510300"))
        )
        #expect(result.valuation.assetID == result.asset.id)
        #expect(result.valuation.value == expectedValue)
    }

    @Test("Draft requires a complete venue and symbol pair")
    func instrumentPairValidation() throws {
        var draft = AssetEditorDraft()
        draft.name = "基金"
        draft.category = .fund
        draft.market = .unitedStates
        draft.currency = .usd
        draft.currentValue = "100"
        draft.tradingVenue = .nasdaq

        #expect(throws: AssetEditorDraftError.invalidInstrument) { try draft.build() }
        draft.instrumentSymbol = "AAPL"
        #expect(try draft.build().asset.instrumentIdentifier?.canonical == "XNAS:AAPL")
    }

    @Test("Existing draft preserves its instrument mapping")
    func existingInstrumentMapping() throws {
        let identifier = try InstrumentIdentifier(venue: .hongKong, symbol: "0700")
        let asset = try Asset(
            name: "腾讯控股",
            category: .stock,
            market: .hongKong,
            currency: .hkd,
            liquidity: .medium,
            instrumentIdentifier: identifier,
            quantity: 100
        )
        var draft = AssetEditorDraft(asset: asset, valuation: nil)
        draft.currentValue = "50000"

        #expect(draft.tradingVenue == .hongKong)
        #expect(draft.instrumentSymbol == "0700")
        #expect(try draft.build().asset.instrumentIdentifier == identifier)
    }

    @Test("Stock drafts require the verified creation flow and keep saved identity immutable")
    func stockIdentityAndQuantityRules() throws {
        var newDraft = AssetEditorDraft()
        newDraft.name = "Apple"
        newDraft.category = .stock
        newDraft.market = .unitedStates
        newDraft.currency = .usd
        newDraft.currentValue = "100"
        newDraft.quantity = "1"
        newDraft.tradingVenue = .nasdaq
        newDraft.instrumentSymbol = "AAPL"
        #expect(throws: AssetEditorDraftError.invalidInstrument) {
            try newDraft.build()
        }

        let identifier = try InstrumentIdentifier(
            venue: .nasdaq,
            symbol: "AAPL"
        )
        let asset = try Asset(
            name: "Apple Inc",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high,
            instrumentIdentifier: identifier,
            quantity: 1
        )
        var existing = AssetEditorDraft(
            asset: asset,
            valuation: nil
        )
        existing.currentValue = "100"
        existing.name = "Renamed"
        #expect(throws: AssetEditorDraftError.stockAssociationImmutable) {
            try existing.build()
        }
        existing.name = asset.name
        existing.quantity = ""
        #expect(throws: AssetEditorDraftError.invalidQuantity) {
            try existing.build()
        }
        existing.quantity = "1.5"
        #expect(throws: AssetEditorDraftError.invalidQuantity) {
            try existing.build()
        }
    }

    @Test("Draft exposes and preserves optional account ownership")
    func accountOwnership() throws {
        let accountID = UUID()
        let asset = try Asset(
            name: "活期存款",
            category: .deposit,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: accountID
        )
        var draft = AssetEditorDraft(asset: asset, valuation: nil)
        draft.currentValue = "1000"

        #expect(draft.accountID == accountID)
        #expect(try draft.build().asset.accountID == accountID)

        draft.accountID = nil
        #expect(try draft.build().asset.accountID == nil)
    }

    @Test("Editing an existing asset preserves valuation provenance")
    func existingValuationProvenance() throws {
        let asset = try Asset(
            name: "自住房",
            category: .realEstate,
            market: .notApplicable,
            currency: .cny,
            liquidity: .illiquid
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(2_000_000, currency: .cny),
            asOf: Date(timeIntervalSinceReferenceDate: 456),
            source: "独立评估报告",
            method: .appraisal,
            note: "由持证评估师出具"
        )

        let draft = AssetEditorDraft(asset: asset, valuation: valuation)

        #expect(draft.valuationSource == valuation.source)
        #expect(draft.valuationMethod == valuation.method)
        #expect(draft.valuationNote == valuation.note)
    }

    @Test("Editing an existing asset preserves the valuation identifier when building")
    func existingValuationIdentifierBuilds() throws {
        let asset = try Asset(
            name: "自住房",
            category: .realEstate,
            market: .notApplicable,
            currency: .cny,
            liquidity: .illiquid
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(2_000_000, currency: .cny),
            asOf: Date(timeIntervalSinceReferenceDate: 456),
            source: "独立评估报告",
            method: .appraisal
        )
        var draft = AssetEditorDraft(asset: asset, valuation: valuation)
        draft.currentValue = "2100000"

        #expect(try draft.build().valuation.id == valuation.id)
    }

    @Test("A valuation-update draft appends dated evidence instead of replacing history")
    func valuationUpdateAppendsEvidence() throws {
        let asset = try Asset(
            name: "自住房",
            category: .realEstate,
            market: .notApplicable,
            currency: .cny,
            liquidity: .illiquid
        )
        let original = try Valuation(
            assetID: asset.id,
            value: Money(
                2_000_000,
                currency: .cny
            ),
            asOf: Date(
                timeIntervalSinceReferenceDate:
                    456
            ),
            source: "旧评估报告",
            method: .appraisal
        )
        let updateDate = Date(
            timeIntervalSinceReferenceDate:
                9_999
        )
        var draft = AssetEditorDraft(
            asset: asset,
            valuation: original,
            appendingValuationAt:
                updateDate
        )
        draft.currentValue = "2100000"

        let updated = try draft.build()
            .valuation

        #expect(updated.id != original.id)
        #expect(updated.asOf == updateDate)
        #expect(
            updated.value.amount
                == 2_100_000
        )
        #expect(updated.source == original.source)
    }

    @Test("Saving a valuation-update draft keeps the prior ledger evidence")
    @MainActor
    func valuationUpdatePreservesLedgerHistory()
        async throws
    {
        let asset = try Asset(
            name: "现金储备",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let original = try Valuation(
            assetID: asset.id,
            value: Money(
                100_000,
                currency: .cny
            ),
            asOf: Date(
                timeIntervalSinceReferenceDate:
                    1_000
            ),
            source: "上期对账单",
            method: .manual
        )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                valuations: [original]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        original.asOf
                ),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: original.asOf
        )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: snapshot
                )
        )
        await store.load()
        var draft = AssetEditorDraft(
            asset: asset,
            valuation: original,
            appendingValuationAt: Date(
                timeIntervalSinceReferenceDate:
                    2_000
            )
        )
        draft.currentValue = "105000"
        let update = try draft.build()

        await store.updateAsset(
            update.asset,
            valuation: update.valuation
        )

        let saved = try #require(
            store.snapshot
        )
        #expect(
            saved.portfolio.valuations
                .contains(original)
        )
        #expect(
            saved.portfolio.valuations
                .contains(update.valuation)
        )
        #expect(
            saved.portfolio.valuations
                .filter {
                    $0.assetID == asset.id
                }.count == 2
        )
    }

    @Test("Edited valuation evidence appears in the built valuation")
    func editedValuationEvidenceBuilds() throws {
        var draft = AssetEditorDraft()
        draft.name = "自住房"
        draft.category = .realEstate
        draft.liquidity = .illiquid
        draft.currentValue = "2100000"
        draft.valuationMethod = .appraisal
        draft.valuationSource = "  年度评估报告  "
        draft.valuationNote = "  已复核可比案例  "

        let valuation = try draft.build().valuation

        #expect(valuation.method == .appraisal)
        #expect(valuation.source == "年度评估报告")
        #expect(valuation.note == "已复核可比案例")
    }

    @Test("Valuation source is trimmed and must not be blank")
    func valuationSourceValidation() throws {
        var draft = AssetEditorDraft()
        draft.name = "现金"
        draft.currentValue = "100"
        draft.valuationSource = "  本地对账  "

        #expect(try draft.build().valuation.source == "本地对账")

        draft.valuationSource = " \n\t "
        #expect(throws: AssetEditorDraftError.invalidValuationSource) {
            try draft.build()
        }
    }

    @Test("Valuation notes over 4096 UTF-8 bytes use a field-specific error")
    func valuationNoteValidation() {
        var draft = AssetEditorDraft()
        draft.name = "现金"
        draft.currentValue = "100"
        draft.valuationNote = String(repeating: "a", count: 4_097)

        #expect(throws: AssetEditorDraftError.invalidValuationNote) {
            try draft.build()
        }
    }

    @Test("Draft preserves maturity and renewal evidence for reminders")
    func reminderDates() throws {
        let maturity = try FinancialDate(year: 2027, month: 1, day: 15)
        let renewal = try FinancialDate(year: 2026, month: 12, day: 1)
        let asset = try Asset(
            name: "储蓄保险",
            category: .insuranceCashValue,
            market: .notApplicable,
            currency: .cny,
            liquidity: .low,
            maturityDate: maturity,
            renewalDate: renewal
        )
        var draft = AssetEditorDraft(asset: asset, valuation: nil)
        draft.currentValue = "80000"

        let rebuilt = try draft.build().asset
        #expect(rebuilt.maturityDate == maturity)
        #expect(rebuilt.renewalDate == renewal)
        #expect(draft.supportsMaturityDate)
        #expect(draft.supportsRenewalDate)
    }

    @Test("Draft exposes field-specific validation failures")
    func validation() {
        var draft = AssetEditorDraft()
        draft.name = " "
        draft.currentValue = "not-a-number"
        draft.quantity = "-"

        #expect(throws: AssetEditorDraftError.invalidName) { try draft.build() }
        draft.name = "现金"
        #expect(throws: AssetEditorDraftError.invalidCurrentValue) { try draft.build() }
        draft.currentValue = "100"
        #expect(throws: AssetEditorDraftError.invalidQuantity) { try draft.build() }
    }

    @Test("Existing asset draft locks its currency and rejects programmatic changes")
    func existingCurrencyIsLocked() throws {
        let asset = try Asset(name: "现金", category: .cash, market: .notApplicable, currency: .cny, liquidity: .high)
        var draft = AssetEditorDraft(asset: asset, valuation: nil)
        draft.currentValue = "100"

        #expect(draft.isCurrencyLocked)
        draft.currency = .usd
        #expect(throws: AssetEditorDraftError.currencyChangeRequiresMigration) { try draft.build() }
    }

    @Test("Editor state blocks dismissal while saving and dismisses only after success")
    func editorSavingState() {
        var state = AssetEditorState()
        #expect(state.canDismiss)
        state.beginSaving()
        #expect(state.isSaving)
        #expect(!state.canDismiss)
        let failedDismiss = state.completeSaving(succeeded: false)
        #expect(!failedDismiss)
        #expect(state.canDismiss)
        state.beginSaving()
        let successfulDismiss = state.completeSaving(succeeded: true)
        #expect(successfulDismiss)
    }
}

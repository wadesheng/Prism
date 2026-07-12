import Foundation
import Testing
@testable import Prism

struct AssetValuationHistoryPresentationTests {
    @Test("History includes only the selected asset and sorts newest first")
    func filtersAndSorts() throws {
        let selectedID = UUID()
        let otherID = UUID()
        let older = try valuation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            assetID: selectedID,
            amount: 100,
            date: Date(timeIntervalSince1970: 100)
        )
        let newer = try valuation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
            assetID: selectedID,
            amount: 120,
            date: Date(timeIntervalSince1970: 200)
        )
        let sameTimeEarlierID = try valuation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            assetID: selectedID,
            amount: 110,
            date: Date(timeIntervalSince1970: 200)
        )
        let unrelated = try valuation(
            id: UUID(),
            assetID: otherID,
            amount: 999,
            date: Date(timeIntervalSince1970: 300)
        )

        let rows = AssetValuationHistoryPresentation.build(
            assetID: selectedID,
            valuations: [older, unrelated, newer, sameTimeEarlierID]
        )

        #expect(rows.map(\.id) == [sameTimeEarlierID.id, newer.id, older.id])
        #expect(rows.map(\.value) == [sameTimeEarlierID.value, newer.value, older.value])
    }

    @Test("History keeps valuation evidence")
    func keepsEvidence() throws {
        let assetID = UUID()
        let asOf = Date(timeIntervalSince1970: 400)
        let item = try Valuation(
            assetID: assetID,
            value: Money(88, currency: .cny),
            asOf: asOf,
            source: "Manual review",
            method: .appraisal,
            note: "Independent appraisal report"
        )

        let row = try #require(
            AssetValuationHistoryPresentation.build(
                assetID: assetID,
                valuations: [item]
            ).first
        )

        #expect(row.id == item.id)
        #expect(row.value == item.value)
        #expect(row.asOf == asOf)
        #expect(row.source == "Manual review")
        #expect(row.method == .appraisal)
        #expect(row.note == "Independent appraisal report")
    }

    @Test("History preserves a missing valuation note")
    func keepsMissingNote() throws {
        let assetID = UUID()
        let item = try Valuation(
            assetID: assetID,
            value: Money(88, currency: .cny),
            asOf: Date(timeIntervalSince1970: 400),
            source: "Manual review",
            method: .appraisal,
            note: nil
        )

        let row = try #require(
            AssetValuationHistoryPresentation.build(
                assetID: assetID,
                valuations: [item]
            ).first
        )

        #expect(row.note == nil)
    }

    @Test("Every valuation method has a stable user-facing label")
    func methodLabels() {
        #expect(ValuationMethod.marketPrice.displayName == "市场价格")
        #expect(ValuationMethod.manual.displayName == "手工录入")
        #expect(ValuationMethod.appraisal.displayName == "评估值")
    }

    private func valuation(
        id: UUID,
        assetID: UUID,
        amount: Decimal,
        date: Date
    ) throws -> Valuation {
        try Valuation(
            id: id,
            assetID: assetID,
            value: Money(amount, currency: .cny),
            asOf: date,
            source: "Manual",
            method: .manual
        )
    }
}

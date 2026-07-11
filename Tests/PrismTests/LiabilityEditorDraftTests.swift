import Foundation
import Testing
@testable import Prism

@Suite("Liability editor draft")
struct LiabilityEditorDraftTests {
    @Test("Builds a validated liability from percent and optional fields")
    func buildsLiability() throws {
        var draft = LiabilityEditorDraft()
        draft.name = "  房屋贷款  "
        draft.kind = .mortgage
        draft.currency = .cny
        draft.balance = "850000.50"
        draft.annualInterestRatePercent = "3.25"
        draft.monthlyPayment = "5200"
        draft.hasDueDate = true
        draft.dueDate = Date(timeIntervalSince1970: 1_900_000_000)

        let liability = try draft.build()

        #expect(liability.id == draft.id)
        #expect(liability.name == "房屋贷款")
        #expect(liability.kind == .mortgage)
        #expect(liability.balance == (try Money(Decimal(string: "850000.50")!, currency: .cny)))
        #expect(liability.annualInterestRate == Decimal(string: "0.0325"))
        #expect(liability.monthlyPayment == (try Money(5200, currency: .cny)))
        #expect(liability.dueDate == draft.dueDate)
    }

    @Test("Empty optional fields stay absent")
    func optionalFieldsStayAbsent() throws {
        var draft = LiabilityEditorDraft()
        draft.name = "信用卡"
        draft.balance = "0"
        draft.annualInterestRatePercent = "0"

        let liability = try draft.build()

        #expect(liability.monthlyPayment == nil)
        #expect(liability.dueDate == nil)
    }

    @Test("Rejects malformed and out-of-range financial input")
    func rejectsInvalidInput() {
        var draft = LiabilityEditorDraft()
        #expect(throws: LiabilityEditorDraftError.invalidName) { try draft.build() }

        draft.name = "贷款"
        draft.balance = "-1"
        draft.annualInterestRatePercent = "3"
        #expect(throws: LiabilityEditorDraftError.invalidBalance) { try draft.build() }

        draft.balance = "100"
        draft.annualInterestRatePercent = "100.01"
        #expect(throws: LiabilityEditorDraftError.invalidAnnualInterestRate) { try draft.build() }

        draft.annualInterestRatePercent = "3"
        draft.monthlyPayment = "abc"
        #expect(throws: LiabilityEditorDraftError.invalidMonthlyPayment) { try draft.build() }
    }

    @Test("Editing round-trips all liability fields")
    func editRoundTrip() throws {
        let original = try Liability(
            name: "消费贷",
            kind: .consumerLoan,
            balance: Money(12000, currency: .hkd),
            annualInterestRate: Decimal(string: "0.086")!,
            monthlyPayment: Money(1200, currency: .hkd),
            dueDate: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let rebuilt = try LiabilityEditorDraft(liability: original).build()

        #expect(rebuilt == original)
    }
}

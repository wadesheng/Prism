import Foundation
import Testing
@testable import Prism

@Suite("AccountEditorDraftTests")
struct AccountEditorDraftTests {
    @Test("Account draft builds all user-editable account attributes")
    func buildsAccount() throws {
        let institution = try Institution(name: "招商银行")
        var draft = AccountEditorDraft()
        draft.name = "储蓄账户"
        draft.institutionID = institution.id
        draft.type = .bank
        draft.baseCurrency = .cny
        draft.purpose = .emergencyReserve
        draft.accessibility = .immediatelyAvailable
        draft.targetCashCeiling = "50000"

        let account = try draft.build()

        #expect(account.name == "储蓄账户")
        #expect(account.institutionID == institution.id)
        #expect(account.targetCashCeiling == (try Money(50_000, currency: .cny)))
        #expect(!account.isArchived)
    }

    @Test("Editing an account preserves its identity and archive state")
    func preservesIdentity() throws {
        let original = try Account(
            name: "证券账户",
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .conditional,
            isArchived: true
        )
        var draft = AccountEditorDraft(account: original)
        draft.name = "美股证券账户"

        let edited = try draft.build()

        #expect(edited.id == original.id)
        #expect(edited.isArchived)
        #expect(edited.name == "美股证券账户")
    }

    @Test("Blank ceiling stays absent and malformed ceiling is rejected")
    func ceilingValidation() throws {
        var draft = AccountEditorDraft()
        draft.name = "现金账户"
        draft.targetCashCeiling = " "
        #expect(try draft.build().targetCashCeiling == nil)

        draft.targetCashCeiling = "abc"
        #expect(throws: AccountEditorDraftError.invalidTargetCashCeiling) {
            try draft.build()
        }
    }

    @Test("Account workspace summaries render numeric counts")
    func workspaceSummaries() throws {
        let total = AccountTotal(
            value: Money.zero(currency: .cny),
            includedAssetIDs: [],
            missingValuationAssetIDs: [UUID(), UUID()],
            missingExchangeRateAssetIDs: [UUID()]
        )

        #expect(AccountWorkspacePresentation.unassignedAssetSummary(count: 3) == "未归属资产 3 项")
        #expect(
            AccountWorkspacePresentation.partialTotalSummary(total)
                == "部分结果：缺估值 2 项，缺汇率 1 项。"
        )
    }
}

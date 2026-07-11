import Foundation
import Testing
@testable import Prism

@Suite("Action plan presentation")
struct ActionPlanPresentationTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_783_756_800)
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("Confirmation defaults to review in 14 days and target in 30 days")
    func confirmationDefaults() throws {
        var draft = try ActionPlanConfirmationDraft(
            referenceDate: referenceDate,
            timeZone: utc
        )
        let expectedReview = try FinancialDate(year: 2026, month: 7, day: 25)
        let expectedTarget = try FinancialDate(year: 2026, month: 8, day: 10)
        #expect(draft.reviewDate == expectedReview)
        #expect(draft.targetDate == expectedTarget)
        #expect(draft.validationMessage == nil)

        draft.title = "   "
        #expect(draft.validationMessage == "请输入计划名称。")
        draft.title = "配置复核"
        draft.reviewDate = try FinancialDate(year: 2026, month: 8, day: 11)
        #expect(draft.validationMessage == "复盘日不能晚于目标日。")
        draft.reviewDate = try FinancialDate(year: 2026, month: 7, day: 10)
        draft.targetDate = try FinancialDate(year: 2026, month: 7, day: 10)
        #expect(draft.validationMessage == "复盘日和目标日不能早于确认日。")
    }

    @Test("Status and unavailable copy stay explicit and honest")
    func statusAndCopy() {
        #expect(ActionPlanPresenter.status(
            archived: false,
            complete: false,
            requiresReconfirmation: false
        ) == .active)
        #expect(ActionPlanPresenter.status(
            archived: false,
            complete: true,
            requiresReconfirmation: false
        ) == .completed)
        #expect(ActionPlanPresenter.status(
            archived: true,
            complete: false,
            requiresReconfirmation: false
        ) == .archived)
        #expect(ActionPlanPresenter.status(
            archived: false,
            complete: false,
            requiresReconfirmation: true
        ) == .reconfirmationRequired)
        #expect(ActionPlanPresenter.status(
            archived: false,
            complete: true,
            requiresReconfirmation: true
        ) == .completed)
        #expect(ActionPlanPresenter.unavailableReason(
            for: .allocationPolicyMissing
        ) == "请先设置类别配置区间。")
        #expect(ActionPlanPresenter.reviewGapText(
            .attributionUnavailable
        ).contains("不能归因"))
    }
}

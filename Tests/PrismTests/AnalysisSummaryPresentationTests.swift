import Foundation
import Testing
@testable import Prism

@Suite("Local analysis summary")
struct AnalysisSummaryPresentationTests {
    @Test("A zero-issue summary stays useful and binds report identity")
    func zeroIssues() throws {
        let fixture = try completeFixture()
        let summary = AnalysisSummaryPresenter().present(
            report: fixture.report,
            ledger: fixture.ledger,
            dataCompletionItems: [],
            reminders: []
        )

        #expect(summary.state == .complete)
        #expect(summary.issues.isEmpty)
        #expect(summary.currency == fixture.ledger.reportingCurrency)
        #expect(summary.referenceDate == fixture.referenceDate)
        #expect(summary.ledgerRevision == fixture.ledger.revision)
        #expect(summary.conclusion.contains("净资产"))
        #expect(summary.conclusion.contains("暂无需优先处理"))
        #expect(summary.nextDecision != nil)
        #expect(summary.nextDecision?.title == "查看长期财富与退休覆盖")
        #expect(summary.nextDecision?.destination == .longTermPlanning)
    }

    @Test("Every issue explains status, impact, action, completion, and local evidence")
    func actionableIssueContract() throws {
        let fixture = try completeFixture()
        let items = [
            completionItem(
                id: "cash",
                urgency: .critical,
                requirement: .blocking
            ),
            completionItem(
                id: "risk",
                urgency: .info,
                requirement: .enhancement
            ),
        ]
        let summary = AnalysisSummaryPresenter().present(
            report: fixture.report,
            ledger: fixture.ledger,
            dataCompletionItems: items,
            reminders: []
        )

        #expect(summary.state == .incomplete)
        #expect(summary.issues.count == 2)
        #expect(summary.issues.allSatisfy {
            !$0.status.isEmpty
                && !$0.actualImpact.isEmpty
                && !$0.actionTitle.isEmpty
                && !$0.completionCondition.isEmpty
                && $0.localEvidence.contains("账本修订")
        })
        #expect(summary.issues.first?.destination
            == .dataCompletion(DataCompletionItemID("cash")))
        #expect(summary.conclusion.contains("关键数据"))
        #expect(summary.conclusion.contains("不按 0"))
        #expect(summary.nextDecision == nil)
    }

    @Test("More than three issues use deterministic local severity ordering")
    func deterministicTopThree() throws {
        let fixture = try completeFixture()
        let items = [
            completionItem(
                id: "warning-b",
                urgency: .warning,
                requirement: .blocking
            ),
            completionItem(
                id: "critical-b",
                urgency: .critical,
                requirement: .blocking
            ),
            completionItem(
                id: "info-a",
                urgency: .info,
                requirement: .enhancement
            ),
            completionItem(
                id: "critical-a",
                urgency: .critical,
                requirement: .blocking
            ),
            completionItem(
                id: "warning-a",
                urgency: .warning,
                requirement: .enhancement
            ),
        ]
        let presenter = AnalysisSummaryPresenter()

        let first = presenter.present(
            report: fixture.report,
            ledger: fixture.ledger,
            dataCompletionItems: items,
            reminders: []
        )
        let second = presenter.present(
            report: fixture.report,
            ledger: fixture.ledger,
            dataCompletionItems: items.reversed(),
            reminders: []
        )

        #expect(first.issues.count == 3)
        #expect(first.issues.map(\.id) == [
            "data:critical-a",
            "data:critical-b",
            "data:warning-b",
        ])
        #expect(second.issues == first.issues)
    }

    @Test("A stale valuation appears only once across completion and reminder sources")
    func deduplicatesStaleValuation() throws {
        let ledger = try DevelopmentAnalysisFixture
            .snapshot(for: .stale)
        let referenceDate =
            PreviewData.completeAnalysisReferenceDate
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: referenceDate,
            staleAfterDays: 30,
            evidence: .empty
        )
        let item = try #require(
            DataCompletionPresenter().items(
                for: ledger,
                referenceDate: referenceDate,
                staleAfterDays: 30
            ).first {
                if case .assetValuation =
                    $0.destination {
                    return $0.status
                        == .pendingUpdate
                }
                return false
            }
        )
        let assetID = try #require(
            {
                if case let .assetValuation(
                    assetID
                ) = item.destination {
                    return assetID
                }
                return nil
            }()
        )
        let reminders =
            FinancialReminderEngine(
                staleAfterDays: 30
            ).evaluate(
                ledger: ledger,
                referenceDate: referenceDate
            ).filter {
                $0.kind == .staleData
                    && $0.entityID == assetID
            }
        #expect(reminders.count == 1)

        let summary =
            AnalysisSummaryPresenter().present(
                report: report,
                ledger: ledger,
                dataCompletionItems: [item],
                reminders: reminders
            )

        #expect(summary.issues.count == 1)
        #expect(
            summary.issues.first?.id
                == "data:\(item.id)"
        )
        #expect(
            summary.conclusion
                .contains("1 项增强或维护事项")
        )
        #expect(summary.state == .maintenance)
    }

    @Test("A missing valuation suppresses the overlapping asset-review reminder")
    func deduplicatesMissingValuationReview()
        throws
    {
        let ledger = try DevelopmentAnalysisFixture
            .snapshot(for: .partial)
        let referenceDate =
            PreviewData.completeAnalysisReferenceDate
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: referenceDate,
            staleAfterDays: 30,
            evidence: .empty
        )
        let item = try #require(
            DataCompletionPresenter().items(
                for: ledger,
                referenceDate: referenceDate,
                staleAfterDays: 30
            ).first {
                if case .assetValuation =
                    $0.destination {
                    return true
                }
                return false
            }
        )
        let assetID = try #require(
            {
                if case let .assetValuation(
                    assetID
                ) = item.destination {
                    return assetID
                }
                return nil
            }()
        )
        let reminders =
            FinancialReminderEngine(
                staleAfterDays: 30
            ).evaluate(
                ledger: ledger,
                referenceDate: referenceDate
            ).filter {
                $0.kind == .assetReview
                    && $0.entityID == assetID
            }
        #expect(reminders.count == 1)

        let summary =
            AnalysisSummaryPresenter().present(
                report: report,
                ledger: ledger,
                dataCompletionItems: [item],
                reminders: reminders
            )

        #expect(summary.issues.count == 1)
        #expect(
            summary.issues.first?.id
                == "data:\(item.id)"
        )
    }

    private func completionItem(
        id: String,
        urgency: FinancialReminderSeverity,
        requirement: DataCompletionRequirement
    ) -> DataCompletionItem {
        DataCompletionItem(
            id: id,
            status: requirement == .blocking
                ? .needsData : .pendingDecision,
            requirement: requirement,
            urgency: urgency,
            title: "事项 \(id)",
            detail: "本地事实影响 \(id)",
            missingFields: ["字段 \(id)"],
            affectedResults: ["结论 \(id)"],
            actionTitle: "处理 \(id)",
            completionCondition: "保存 \(id) 后自动消失。",
            destination: .cashFlow
        )
    }

    private func completeFixture() throws -> (
        ledger: LedgerSnapshot,
        report: DeterministicAnalysisReport,
        referenceDate: Date
    ) {
        let ledger = try PreviewData.completeAnalysisSnapshot()
        let referenceDate =
            PreviewData.completeAnalysisReferenceDate
        let evidence = try PreviewData.completeAnalysisEvidence(
            snapshot: ledger,
            referenceDate: referenceDate
        )
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: referenceDate,
            staleAfterDays: 30,
            evidence: evidence
        )
        return (ledger, report, referenceDate)
    }
}

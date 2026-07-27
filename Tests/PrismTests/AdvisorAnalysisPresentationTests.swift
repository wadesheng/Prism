import Foundation
import Testing
@testable import Prism

@Suite("Cloud advisor presentation")
struct AdvisorAnalysisPresentationTests {
    @Test("A verified report wins over generation and errors while preserving status banners")
    func verifiedReportPriority() throws {
        let report = try makeReport()
        let value = AdvisorAnalysisPresentation.present(
            keyStatus: .configured,
            connectionStatus: .failed(.networkUnavailable),
            generationStatus: .generating,
            latestReport: report,
            staleMetadata: nil,
            initializationFailure: nil,
            isPreparing: false
        )

        #expect(value.phase == .report)
        #expect(value.report == AdvisorReportPresentation(report: report))
        #expect(value.isGenerating)
        #expect(value.statusMessage?.contains("保留上一份") == true)
        #expect(value.secondaryMessage?.contains("连接") == true)
    }

    @Test("A verified report remains visible without a key and exposes Settings")
    func reportWithoutKey() throws {
        let report = try makeReport()
        let ledger = try ledger(revision: report.sourceLedgerRevision)
        let value = AdvisorAnalysisPresentation.present(
            keyStatus: .missing,
            connectionStatus: .idle,
            generationStatus: .idle,
            latestReport: report,
            staleMetadata: nil,
            initializationFailure: nil,
            isPreparing: false,
            ledgerSnapshot: ledger
        )

        #expect(value.phase == .report)
        #expect(value.report != nil)
        #expect(!value.canGenerate)
        #expect(value.showsSettings)
        #expect(value.statusMessage?.contains("API Key") == true)
    }

    @Test("A ledger revision change invalidates visible report content without generation")
    func revisionChangeBecomesStale() throws {
        let report = try makeReport()
        let current = AdvisorAnalysisPresentation.present(
            keyStatus: .configured,
            connectionStatus: .idle,
            generationStatus: .idle,
            latestReport: report,
            staleMetadata: nil,
            initializationFailure: nil,
            isPreparing: false,
            ledgerSnapshot: try ledger(revision: report.sourceLedgerRevision)
        )
        let changed = AdvisorAnalysisPresentation.present(
            keyStatus: .configured,
            connectionStatus: .idle,
            generationStatus: .idle,
            latestReport: report,
            staleMetadata: nil,
            initializationFailure: nil,
            isPreparing: false,
            ledgerSnapshot: try ledger(revision: report.sourceLedgerRevision + 1)
        )

        #expect(current.phase == .report)
        #expect(current.report != nil)
        #expect(changed.phase == .stale)
        #expect(changed.report == nil)
        #expect(changed.staleMessage?.contains("账本修订") == true)
        #expect(!changed.isGenerating)
    }

    @Test("Every cancellable combination keeps the API usage warning")
    func cancellableCombinations() throws {
        let report = try makeReport()
        let current = AdvisorAnalysisPresentation.present(
            keyStatus: .configured, connectionStatus: .idle,
            generationStatus: .generating, latestReport: report,
            staleMetadata: nil, initializationFailure: nil, isPreparing: false,
            ledgerSnapshot: try ledger(revision: report.sourceLedgerRevision)
        )
        let stale = AdvisorAnalysisPresentation.present(
            keyStatus: .configured, connectionStatus: .idle,
            generationStatus: .generating, latestReport: report,
            staleMetadata: nil, initializationFailure: nil, isPreparing: false,
            ledgerSnapshot: try ledger(revision: report.sourceLedgerRevision + 1)
        )
        let empty = present(generation: .generating, key: .configured)
        for value in [current, stale, empty] {
            #expect(value.canCancel)
            #expect(AdvisorAnalysisPresentation.cancellationDisclosure.contains("API 用量"))
        }
        #expect(stale.phase == .stale)
        #expect(stale.report == nil)
        #expect(stale.statusMessage?.contains("正在生成") == true)
    }

    @Test("Input disclosure previews the fixed wire schema without misleading live counts")
    func inputDisclosure() {
        let scope = AdvisorInputDisclosurePresentation()
        #expect(scope.title == "固定结构化字段范围（本地预览）")
        #expect(scope.groups.map(\.title) == AdvisorAnalysisInputDisclosure.groups.map(\.title))
        #expect(scope.groups.flatMap(\.fieldPaths).contains("metrics[].value"))
        #expect(scope.groups.flatMap(\.fieldPaths).contains("allocations[].adjustmentToTarget"))
        #expect(scope.groups.flatMap(\.fieldPaths).contains("goals[].fundingGap"))
        #expect(scope.groups.flatMap(\.fieldPaths).contains("proposal.fingerprint"))
        let accountGroup = scope.groups.first { $0.title == "匿名 Account 洞察" }
        #expect(accountGroup?.approvedIdentifiers.contains("account.active.count") == true)
        #expect(accountGroup?.approvedIdentifiers.contains(
            "account.maximum.evidence:<opaque-sha256>"
        ) == true)
        #expect(scope.valueDisclosure.contains("数值"))
        #expect(scope.valueDisclosure.contains("枚举"))
        #expect(scope.valueDisclosure.contains("匿名 Account"))
        #expect(scope.valueDisclosure.contains("不透明证据 ID"))
        #expect(scope.releaseBoundaryDisclosure.contains("Daily Brief"))
        #expect(scope.releaseBoundaryDisclosure.contains("24 KiB"))
        #expect(scope.releaseBoundaryDisclosure.contains("URL"))
        #expect(scope.privacyText.contains("0 个资讯 URL"))
        #expect(scope.privacyText.contains("资产名称"))
        for banned in [
            "证券代码", "Account/Institution 名称", "逐 Account 余额",
            "Transfer 明细", "金融账号", "内部 UUID", "备注", "路径",
        ] {
            #expect(scope.privacyText.contains(banned))
        }
    }

    @Test("Empty-state priority is generating, stale, error, ready, then missing key")
    func emptyStatePriority() throws {
        let report = try makeReport()
        let stale = try StoredLatestAdvisorReport(report: report).metadata

        #expect(present(generation: .generating, stale: stale, key: .missing).phase == .generating)
        #expect(present(generation: .idle, stale: stale, key: .missing).phase == .stale)
        #expect(present(generation: .failed(.timeout), stale: nil, key: .configured).phase == .failure)
        #expect(present(connection: .failed(.invalidKey), key: .configured).phase == .failure)
        #expect(present(key: .configured).phase == .ready)
        #expect(present(key: .missing).phase == .missingKey)
        #expect(present(key: .loading, preparing: true).phase == .loading)
    }

    @Test("Every stable error has actionable Chinese copy and never leaks raw details")
    func stableErrorCopy() {
        let errors: [AdvisorUserError] = [
            .missingKey, .invalidKey, .permissionDenied, .rateLimitedOrQuota,
            .timeout, .networkUnavailable, .serviceUnavailable, .refusal,
            .incompleteResponse, .invalidResponse, .staleData, .secureStorage,
            .cancelled,
        ]
        for error in errors {
            let copy = AdvisorAnalysisPresentation.message(for: error)
            #expect(!copy.isEmpty)
            #expect(!copy.contains("sk-"))
            #expect(!copy.localizedCaseInsensitiveContains("response body"))
        }
        let combined = errors.map { AdvisorAnalysisPresentation.message(for: $0) }.joined()
        for banned in ["买入", "卖出", "具体证券推荐", "自动交易"] {
            #expect(!combined.contains(banned))
        }
    }

    @Test("Privacy and billing copy describes the precise cloud boundary")
    func privacyCopy() {
        let privacy = AdvisorAnalysisPresentation.privacyDisclosure
        for required in [
            "匿名 Account 聚合证据", "资产名称", "证券代码", "交易明细",
            "Account/Institution 名称", "逐 Account 余额", "Transfer 明细",
            "金融账号", "内部 UUID", "备注", "路径", "store:false", "OpenAI",
        ] {
            #expect(privacy.contains(required))
        }
        #expect(!privacy.contains("OpenAI 不会保留"))
        #expect(!privacy.contains("完全不保留"))
        #expect(AdvisorAnalysisPresentation.billingDisclosure.contains("OpenAI 账户"))
        #expect(AdvisorAnalysisPresentation.billingDisclosure.contains("费用"))
        let deepSeek = AdvisorAnalysisPresentation.analysisDisclosure(
            for: .deepSeekChatCompletions
        )
        #expect(deepSeek.contains("不追加 API 调用"))
        #expect(deepSeek.contains("本地安全报告"))
    }

    @Test("Report presentation exposes local labels and values, never internal citation IDs")
    func reportFactsAreUserFacing() throws {
        let value = AdvisorReportPresentation(report: try makeReport())
        let allEvidence = value.conclusion.evidence
            + value.sections.flatMap(\.items).flatMap(\.evidence)
        #expect(!allEvidence.isEmpty)
        #expect(allEvidence.allSatisfy { $0.contains("：") })
        for forbiddenPrefix in ["balance.", "cashFlow.", "health.", "quality.", "allocation:", "goal:"] {
            #expect(!allEvidence.contains { $0.contains(forbiddenPrefix) })
        }
        #expect(value.generatedAtText.contains("生成"))
        #expect(value.ledgerRevisionText.contains("账本修订"))
        #expect(value.modelText.contains("模型"))
        #expect(value.confidenceText.contains("置信度"))
    }

    @Test("Report sections preserve every non-empty semantic collection without merging")
    func semanticSections() throws {
        let value = AdvisorReportPresentation(report: try makeRichReport())

        #expect(value.sections.map(\.kind) == [
            .support, .counterevidence, .advantages,
            .scenarios, .categoryPlans, .triggers, .reviewConditions,
        ])
        #expect(value.sections.map(\.title) == [
            "支持证据", "反证", "优势",
            "情景", "类别计划", "触发条件", "复核条件",
        ])
        #expect(value.sections.first(where: { $0.kind == .support })?.items.count == 1)
        #expect(value.sections.first(where: { $0.kind == .advantages })?.items.count == 1)
        let plan = try #require(
            value.sections.first(where: { $0.kind == .categoryPlans })?.items.first
        )
        #expect(plan.proposalTaskID?.hasPrefix("proposal:") == true)
        #expect(value.sections.first(where: { $0.kind == .triggers })?.items.count == 1)
        #expect(value.sections.first(where: { $0.kind == .reviewConditions })?.items.count == 1)
        #expect(value.decisionEvidence.count == 2)
        #expect(value.risksAndLimitations.count == 2)
        #expect(value.nextSteps.count == 3)
    }

    @Test("A completed analysis leads with concrete facts and omits empty modules")
    func completedAnalysisIsImmediatelyUseful() throws {
        let value = AdvisorReportPresentation(report: try makeRichReport())

        #expect(value.conclusion.summary.contains("净资产"))
        #expect(value.conclusion.summary.contains("¥"))
        #expect(value.sections.allSatisfy { !$0.items.isEmpty })
        #expect(value.sections.count >= 4)

        let visibleText = ([value.conclusion] + value.sections.flatMap(\.items))
            .flatMap { [$0.summary] + $0.evidence }
            .joined(separator: " ")
        for wireIdentifier in [
            "balance.netWorth", "cashFlow.netCashFlow", "health.debtRatio",
            "allocation:cash", "overallBalance", "cashFlowSupport",
        ] {
            #expect(!visibleText.contains(wireIdentifier))
        }
    }

    @Test("DeepSeek fallback presents a useful set of named financial indicators")
    func deepSeekFallbackIndicatorsAreUseful() throws {
        let value = AdvisorReportPresentation(report: try makeDeepSeekFallbackReport())
        let evidence = ([value.conclusion] + value.sections.flatMap(\.items))
            .flatMap(\.evidence)
        let visibleText = evidence.joined(separator: " ")

        #expect(value.keyMetrics.count >= 5)
        #expect(value.keyMetrics.contains { $0.contains("月度净现金流") })
        #expect(value.keyMetrics.contains { $0.contains("负债率") })

        for required in [
            "净资产", "月度净现金流", "负债率", "偿债压力",
            "现金当前占比", "缺少成本数据",
        ] {
            #expect(visibleText.contains(required))
        }
        for placeholder in [
            "财务指标", "匿名账户事实", "数据问题数量", "notDepleting",
        ] {
            #expect(!visibleText.contains(placeholder))
        }
    }

    @Test("Key draft clearing policy removes the complete secret on disappearance")
    func keyDraftClearing() {
        #expect(AdvisorKeyDraftPolicy.clearedOnDisappear("sk-secret-value") == "")
        let operation = AdvisorKeyDraftPolicy.beginOperation("sk-captured")
        #expect(operation.captured == "sk-captured")
        #expect(operation.remainingDraft == "")
    }

    private func present(
        generation: AdvisorGenerationStatus = .idle,
        stale: AdvisorReportMetadata? = nil,
        connection: AdvisorConnectionStatus = .idle,
        key: AdvisorKeyStatus,
        preparing: Bool = false
    ) -> AdvisorAnalysisPresentation {
        .present(
            keyStatus: key,
            connectionStatus: connection,
            generationStatus: generation,
            latestReport: nil,
            staleMetadata: stale,
            initializationFailure: nil,
            isPreparing: preparing
        )
    }

    private func makeReport() throws -> AdvisorReport {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: Data(Self.candidateJSON.utf8)
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: "openai.responses",
            requestModelID: "gpt-5.6-sol",
            responseModelID: "gpt-5.6-sol",
            promptVersion: 1,
            generatedAt: input.generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        return try AdvisorReport.finalize(guarded: guarded, audit: audit)
    }

    private func makeRichReport() throws -> AdvisorReport {
        let input = try AdvisorTestSupport.completeInput()
        let proposalTask = try #require(input.proposal?.tasks.first)
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": statement("overallBalance", metrics: ["balance.netWorth"]),
            "support": [statement("cashFlowSupport", metrics: ["cashFlow.netCashFlow"])],
            "counterevidence": [statement(
                "diversificationCounterevidence",
                allocations: ["allocation:cash"]
            )],
            "advantages": [statement("portfolioAdvantage", metrics: ["balance.netWorth"])],
            "risks": [],
            "dataGaps": [],
            "scenarios": [[
                "templateID": "configuredStressInterpretation",
                "scenarioKind": "configuredStress",
                "metricIDs": ["stress.baseline.netWorth"],
                "allocationIDs": [],
                "goalIDs": [],
            ]],
            "plans": [[
                "templateID": "categoryPlanExplanation",
                "proposalTaskID": proposalTask.id,
                "metricIDs": [],
                "allocationIDs": ["allocation:\(proposalTask.category.rawValue)"],
                "goalIDs": [],
            ]],
            "triggers": [statement("reviewTrigger", metrics: ["balance.netWorth"])],
            "reviewConditions": [statement("reviewCondition", metrics: ["balance.netWorth"])],
            "confidence": 0.4,
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: OpenAIAdvisorConfiguration.providerID,
            requestModelID: OpenAIAdvisorConfiguration.requestModelID,
            responseModelID: OpenAIAdvisorConfiguration.requestModelID,
            promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
            generatedAt: input.generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        return try AdvisorReport.finalize(guarded: guarded, audit: audit)
    }

    private func makeDeepSeekFallbackReport() throws -> AdvisorReport {
        let input = try AdvisorTestSupport.completeInput()
        let candidate = try DeepSeekAdvisorRequestFactory().locallyValidatedFallback(
            for: input
        )
        let guarded = try AdvisorCandidateValidator().validate(
            candidate: candidate,
            against: input
        )
        let audit = try AdvisorAuditMetadata(
            providerID: DeepSeekAdvisorConfiguration.providerID,
            requestModelID: DeepSeekAdvisorConfiguration.requestModelID,
            responseModelID: DeepSeekAdvisorConfiguration.requestModelID,
            promptVersion: DeepSeekAdvisorRequestFactory.promptVersion,
            generatedAt: input.generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest,
            generationSource: .localValidatedFallback
        )
        return try AdvisorReport.finalize(guarded: guarded, audit: audit)
    }

    private func ledger(revision: Int) throws -> LedgerSnapshot {
        let base = try PreviewData.sampleSnapshot()
        return try LedgerSnapshot(
            portfolio: base.portfolio,
            exchangeRateBook: base.exchangeRateBook,
            reportingCurrency: base.reportingCurrency,
            analysisInputState: base.analysisInputState,
            revision: revision,
            updatedAt: base.updatedAt
        )
    }

    private func statement(
        _ templateID: String,
        metrics: [String] = [],
        allocations: [String] = []
    ) -> [String: Any] {
        [
            "templateID": templateID,
            "metricIDs": metrics,
            "allocationIDs": allocations,
            "goalIDs": [],
        ]
    }

    private static let candidateJSON = #"{"schemaVersion":1,"conclusion":{"templateID":"overallBalance","metricIDs":["balance.netWorth"],"allocationIDs":[],"goalIDs":[]},"support":[],"counterevidence":[],"advantages":[{"templateID":"portfolioAdvantage","metricIDs":["balance.netWorth"],"allocationIDs":[],"goalIDs":[]}],"risks":[],"dataGaps":[],"scenarios":[],"plans":[],"triggers":[],"reviewConditions":[],"confidence":0.4}"#
}

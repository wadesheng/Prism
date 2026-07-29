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
        let accountGroup = scope.groups.first { $0.title == "匿名账户洞察" }
        #expect(accountGroup?.approvedIdentifiers.contains("account.active.count") == true)
        #expect(accountGroup?.approvedIdentifiers.contains(
            "account.maximum.evidence:<opaque-sha256>"
        ) == true)
        #expect(scope.valueDisclosure.contains("数值"))
        #expect(scope.valueDisclosure.contains("枚举"))
        #expect(scope.valueDisclosure.contains("匿名账户"))
        #expect(scope.valueDisclosure.contains("不透明证据 ID"))
        #expect(scope.releaseBoundaryDisclosure.contains("每日简报"))
        #expect(scope.releaseBoundaryDisclosure.contains("24 KiB"))
        #expect(scope.releaseBoundaryDisclosure.contains("URL"))
        #expect(scope.privacyText.contains("0 个资讯 URL"))
        #expect(scope.privacyText.contains("资产名称"))
        for banned in [
            "证券代码", "账户/机构名称", "逐账户余额",
            "转账明细", "金融账号", "内部 UUID", "备注", "路径",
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
        for error in [
            AdvisorUserError.timeout,
            .networkUnavailable,
            .serviceUnavailable,
            .refusal,
            .incompleteResponse,
            .invalidResponse,
        ] {
            let copy =
                AdvisorAnalysisPresentation
                    .message(for: error)
            #expect(copy.contains("本次结果未保存"))
            #expect(copy.contains("本地分析不受影响"))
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
            "匿名账户聚合证据", "资产名称", "证券代码", "交易明细",
            "账户/机构名称", "逐账户余额", "转账明细",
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
        #expect(deepSeek.contains("整份拒绝"))
        #expect(deepSeek.contains("不保存"))
    }

    @Test("Provider confirmation shows the normalized OpenAI destination and its trust boundary")
    func providerDestinationDisclosure() {
        let official = AdvisorAnalysisPresentation
            .providerUseConfirmationDisclosure(
                for: .openAIResponses,
                openAIBaseURLString: ""
            )
        #expect(
            official.contains(
                "当前 OpenAI Base URL：https://api.openai.com/v1"
            )
        )
        #expect(
            official.contains(
                "只向当前配置的云端接收地址发送"
            )
        )
        #expect(official.contains("OpenAI 官方默认 API 地址"))
        #expect(official.contains("数据接收方为 OpenAI"))
        #expect(official.contains("OpenAI 请求明确设置 store:false"))
        #expect(
            official.contains(
                "API 使用费用由你的 OpenAI 账户承担"
            )
        )
        #expect(!official.contains("可能是第三方"))
        #expect(!official.contains("传输未加密"))

        let customHTTPS = AdvisorAnalysisPresentation
            .providerUseConfirmationDisclosure(
                for: .openAIResponses,
                openAIBaseURLString:
                    " HTTPS://Gateway.Example.com/openai/v1/ "
            )
        #expect(
            customHTTPS.contains(
                "当前 OpenAI Base URL：https://gateway.example.com/openai/v1"
            )
        )
        #expect(customHTTPS.contains("自定义数据接收地址"))
        #expect(customHTTPS.contains("不能假定其由 OpenAI 运营"))
        #expect(customHTTPS.contains("可能是第三方"))
        #expect(customHTTPS.contains("Prism 不验证其身份"))
        #expect(customHTTPS.contains("请求仍会携带 store:false"))
        #expect(
            customHTTPS.contains(
                "不构成自定义地址运营方的保证"
            )
        )
        #expect(
            customHTTPS.contains(
                "可能与 OpenAI 不同"
            )
        )
        #expect(
            customHTTPS.contains(
                "API 用量与费用由该地址运营方的规则决定"
            )
        )
        #expect(
            customHTTPS.contains(
                "OpenAI 官方账户的计费方式不构成"
            )
        )
        #expect(
            !customHTTPS.contains(
                "OpenAI 请求明确设置 store:false"
            )
        )
        #expect(
            !customHTTPS.contains(
                "API 使用费用由你的 OpenAI 账户承担"
            )
        )
        #expect(
            !customHTTPS.contains(
                "OpenAI 仍可能依据其数据控制"
            )
        )
        #expect(
            !customHTTPS.contains(
                "只向 OpenAI 发送"
            )
        )
        #expect(
            !customHTTPS.contains(
                "只向OpenAI发送"
            )
        )
        #expect(!customHTTPS.contains("传输未加密"))

        let customHTTP = AdvisorAnalysisPresentation
            .providerUseConfirmationDisclosure(
                for: .openAIResponses,
                openAIBaseURLString:
                    " HTTP://LOCALHOST:8080/v1/ "
            )
        #expect(
            customHTTP.contains(
                "当前 OpenAI Base URL：http://localhost:8080/v1"
            )
        )
        #expect(customHTTP.contains("HTTP"))
        #expect(customHTTP.contains("传输未加密"))
        #expect(customHTTP.contains("API Key 与分析数据"))
        #expect(customHTTP.contains("读取或篡改"))
        #expect(
            customHTTP.contains(
                "OpenAI 官方的数据处理和保留政策"
            )
        )
        #expect(
            customHTTP.contains(
                "用量与费用由该地址运营方的规则决定"
            )
        )
        #expect(
            !customHTTP.contains(
                "API 使用费用由你的 OpenAI 账户承担"
            )
        )

        let deepSeek = AdvisorAnalysisPresentation
            .providerUseConfirmationDisclosure(
                for: .deepSeekChatCompletions,
                openAIBaseURLString:
                    "http://localhost:8080/v1"
            )
        #expect(!deepSeek.contains("OpenAI Base URL"))
        #expect(!deepSeek.contains("localhost"))
        #expect(deepSeek.contains("只向DeepSeek发送"))
        #expect(
            deepSeek.contains(
                "API 使用费用由你的 DeepSeek 账户承担"
            )
        )
    }

    @Test("Persistent and compact disclosures follow custom endpoint policy and billing")
    func customEndpointPolicyDisclosures() {
        let baseURL = "https://proxy.example.net/v1"
        let persistent = AdvisorAnalysisPresentation
            .privacyDisclosure(
                for: .openAIResponses,
                openAIBaseURLString: baseURL
            )
        let billing = AdvisorAnalysisPresentation
            .billingDisclosure(
                for: .openAIResponses,
                openAIBaseURLString: baseURL
            )
        let compact = AdvisorAnalysisPresentation
            .analysisDisclosure(
                for: .openAIResponses,
                openAIBaseURLString: baseURL
            )

        #expect(persistent.contains("请求仍会携带 store:false"))
        #expect(persistent.contains("以其自身规则为准"))
        #expect(
            !persistent.contains(
                "OpenAI 请求明确设置 store:false"
            )
        )
        #expect(
            billing.contains(
                "费用由该地址运营方的规则决定"
            )
        )
        #expect(
            !billing.contains(
                "费用由你的 OpenAI 账户承担"
            )
        )
        #expect(
            compact.contains(
                "运营方是否支持及如何处理以其规则为准"
            )
        )
        #expect(
            compact.contains(
                "用量与费用由自定义地址运营方规则决定"
            )
        )
        #expect(
            !compact.contains(
                "用量计入你的 OpenAI 账户"
            )
        )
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
            .risks, .scenarios, .categoryPlans, .triggers,
            .reviewConditions,
        ])
        #expect(value.sections.map(\.title) == [
            "支持证据", "反证", "优势",
            "风险", "情景", "类别计划", "触发条件", "复核条件",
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
        #expect(value.risksAndLimitations.count == 3)
        #expect(value.nextSteps.count == 4)
    }

    @Test("A completed analysis leads with concrete facts and omits empty modules")
    func completedAnalysisIsImmediatelyUseful() throws {
        let value = AdvisorReportPresentation(report: try makeRichReport())

        #expect(value.conclusion.summary.contains("净资产"))
        #expect(value.conclusion.summary.contains("¥"))
        #expect(!value.conclusion.summary.contains("可评估状态"))
        #expect(value.risksAndLimitations.allSatisfy { !$0.evidence.isEmpty })
        #expect(value.risksAndLimitations.allSatisfy {
            $0.evidence.contains { $0.contains("¥") || $0.contains("%") }
                && ($0.summary.contains("¥") || $0.summary.contains("%"))
        })
        #expect(value.nextSteps.allSatisfy { !$0.evidence.isEmpty })
        let nextStepText = value.nextSteps.map(\.summary).joined(separator: " ")
        #expect(nextStepText.contains("无需重复评估"))
        #expect(nextStepText.contains("不需要重新生成"))
        #expect(nextStepText.contains("打开本地调整计划"))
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
        let candidate = try DeepSeekAdvisorRequestFactory()
            .locallyValidatedFallback(
                for: input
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
        let proposalTasks = try #require(input.proposal?.tasks)
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": statement("overallBalance", metrics: ["balance.netWorth"]),
            "support": [statement("cashFlowSupport", metrics: ["cashFlow.netCashFlow"])],
            "counterevidence": [statement(
                "diversificationCounterevidence",
                allocations: ["allocation:cash"]
            )],
            "advantages": [statement("portfolioAdvantage", metrics: ["balance.netWorth"])],
            "risks": [statement(
                "configuredStressRisk",
                metrics: ["stress.impact.netWorthChange"]
            )],
            "dataGaps": [],
            "scenarios": [[
                "templateID": "configuredStressInterpretation",
                "scenarioKind": "configuredStress",
                "metricIDs": ["stress.baseline.netWorth"],
                "allocationIDs": [],
                "goalIDs": [],
            ]],
            "plans": proposalTasks.map { task in
                [
                    "templateID": "categoryPlanExplanation",
                    "proposalTaskID": task.id,
                    "metricIDs": [],
                    "allocationIDs": [
                        "allocation:\(task.category.rawValue)",
                    ],
                    "goalIDs": [],
                ] as [String: Any]
            },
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

}

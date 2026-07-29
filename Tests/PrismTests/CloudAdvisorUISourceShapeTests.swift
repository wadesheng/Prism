import Foundation
import Testing

@Suite("Cloud advisor UI source shape")
struct CloudAdvisorUISourceShapeTests {
    @Test("Settings keeps API key in an ephemeral SecureField")
    func secureKeyEntry() throws {
        let source = try source("Sources/Prism/Features/Settings/CloudAdvisorSettingsView.swift")
        #expect(source.contains("SecureField("))
        #expect(source.contains("@State private var apiKeyDraft = \"\""))
        #expect(source.components(separatedBy: "TextField(").count - 1 == 1)
        #expect(source.contains("text: $openAIBaseURLDraft"))
        #expect(!source.contains("TextField(\"API Key"))
        #expect(!source.contains("@AppStorage"))
        #expect(source.contains("apiKeyDraft = \"\""))
        #expect(source.contains(".onDisappear"))
        #expect(source.contains("AdvisorKeyDraftPolicy.clearedOnDisappear"))
        #expect(source.contains("isKeyOperationInFlight"))
        #expect(source.contains(".disabled(isKeyOperationInFlight || selectedProvider == nil)"))
        #expect(source.contains("AdvisorKeyDraftPolicy.beginOperation"))
        #expect(source.contains("保存 API Key"))
        #expect(source.contains("删除 API Key"))
        #expect(source.contains("测试连接"))
    }

    @Test("Base URL editor stays readable at the minimum settings width")
    func adaptiveBaseURLEditor() throws {
        let source = try source(
            "Sources/Prism/Features/Settings/CloudAdvisorSettingsView.swift"
        )

        #expect(
            source.contains(
                "Text(\"Base URL\")"
            )
        )
        #expect(
            source.contains(
                "\"OpenAI API 根地址\","
            )
        )
        #expect(
            source.contains(
                ".labelsHidden()"
            )
        )
        #expect(
            source.contains(
                "Text(\"云端服务\")"
            )
        )
        #expect(
            source.contains(
                "Text(\"固定模型\")"
            )
        )
        #expect(
            !source.contains(
                """
                LabeledContent(
                                    "固定模型",
                """
            )
        )
        #expect(
            !source.contains(
                "TextField(\n                            \"Base URL（留空使用"
            )
        )
    }

    @Test("Card computes one presentation and follows the deterministic header")
    func singlePresentationAndLayoutOrder() throws {
        let card = try source("Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift")
        let analysis = try source("Sources/Prism/Features/Analysis/AnalysisView.swift")
        #expect(card.contains("let presentation = makePresentation()"))
        #expect(!card.contains("private var presentation"))
        let summary = try #require(
            analysis.range(of: "AnalysisSummaryView(")
        )
        let advisor = try #require(analysis.range(of: "AdvisorAnalysisCard("))
        #expect(summary.lowerBound < advisor.lowerBound)
        #expect(card.contains("固定结构化字段范围（本地预览）"))
        #expect(!card.contains("aggregateCountText"))
        #expect(!card.contains("本次发送范围"))
    }

    @Test("Local summary precedes cloud analysis and exposes actionable evidence")
    func localSummaryPrecedesCloudAnalysis() throws {
        let analysis = try source(
            "Sources/Prism/Features/Analysis/AnalysisView.swift"
        )
        let summary = try source(
            "Sources/Prism/Features/Analysis/AnalysisSummaryView.swift"
        )
        let local = try #require(
            analysis.range(
                of: "AnalysisSummaryView("
            )
        )
        let cloud = try #require(
            analysis.range(
                of: "AdvisorAnalysisCard("
            )
        )

        #expect(local.lowerBound < cloud.lowerBound)
        for label in [
            "本地分析摘要", "总体结论", "优先处理",
            "实际影响", "完成条件", "本地依据",
            "无需云端分析", "无需手动重复评估",
            "查看完整影响、完成条件与本地依据",
        ] {
            #expect(summary.contains(label))
        }
        #expect(
            summary.contains(
                "presentation.issues.enumerated()"
            )
        )
        #expect(
            summary.contains(
                "session.drillDown("
            )
        )
        #expect(
            summary.contains(
                ".dataQualityIssue("
            )
        )
    }

    @Test("Analysis card never renders wire field paths or identifier enums as report content")
    func reportSurfaceHidesWireIdentifiers() throws {
        let card = try source("Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift")
        #expect(!card.contains("fieldPaths.joined"))
        #expect(!card.contains("approvedIdentifiers.joined"))
    }

    @Test("Completed reports expose a dedicated key-indicator summary")
    func reportHasKeyIndicatorSummary() throws {
        let report = try source("Sources/Prism/Features/Analysis/AdvisorReportView.swift")
        #expect(report.contains("Label(\"关键指标\""))
        #expect(report.contains("report.keyMetrics"))
    }

    @Test("Analysis keeps cloud control and compact result while records own report bodies")
    func advisorInformationHierarchy() throws {
        let card = try source("Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift")
        let records = try source(
            "Sources/Prism/Features/Reports/RecordsWorkspaceView.swift"
        )
        let history = try source(
            "Sources/Prism/Features/Analysis/AdvisorReportHistoryView.swift"
        )
        #expect(
            card.contains(
                "让云端顾问解释这份分析"
            )
        )
        #expect(card.contains("最近一次云端解释"))
        #expect(
            card.contains(
                "在记录中查看完整报告"
            )
        )
        #expect(card.contains("controlPanel(presentation)"))
        #expect(!card.contains("AdvisorReportView("))
        #expect(
            !card.contains(
                "AdvisorReportHistoryView("
            )
        )
        #expect(
            records.contains(
                "AdvisorReportHistoryView("
            )
        )
        #expect(history.contains("AdvisorReportView("))
        #expect(
            history.contains(
                "AdvisorReportHistoryQuery"
            )
        )
    }

    @Test("Advisor report follows the six decision questions")
    func advisorDecisionNarrative() throws {
        let report = try source("Sources/Prism/Features/Analysis/AdvisorReportView.swift")
        for title in [
            "结论", "依据", "影响", "下一步",
            "完成条件", "重新评估条件",
            "查看报告依据",
        ] {
            #expect(report.contains("\"\(title)\""))
        }
        #expect(report.contains("report.decisionEvidence"))
        #expect(report.contains("report.impactItems"))
        #expect(report.contains("report.actionItems"))
        #expect(
            report.contains(
                "report.completionConditions"
            )
        )
        #expect(
            report.contains(
                "report.reassessmentConditions"
            )
        )
    }

    @Test("Local analysis summarizes gaps and links to the completion center")
    func localCompletenessAndAllocationLayout() throws {
        let analysis = try source("Sources/Prism/Features/Analysis/AnalysisView.swift")
        #expect(analysis.contains("\"数据补全\""))
        #expect(
            analysis.contains(
                ".drillDownToDataCompletionCenter()"
            )
        )
        #expect(analysis.contains("打开数据补全中心"))
        #expect(analysis.contains("选填（增强分析）") == false)
        #expect(analysis.contains("ViewThatFits(in: .horizontal)"))
        #expect(analysis.contains("当前配置均在目标区间内"))
        let presentation = try source(
            "Sources/Prism/Features/Analysis/AnalysisPresentation.swift"
        )
        #expect(presentation.contains("title: \"必填\""))
        #expect(presentation.contains("title: \"选填（增强分析）\""))
    }

    @Test("Asset targets wait for the wealth workspace and preserve their editor intent")
    func assetTargetsDeferEditorPresentation() throws {
        let assets = try source(
            "Sources/Prism/Features/Assets/AssetsView.swift"
        )

        #expect(
            assets.contains(
                "private enum PendingAssetEditorIntent"
            )
        )
        #expect(assets.contains("case valuation"))
        #expect(assets.contains("case details"))
        #expect(
            assets.contains(
                "@State private var pendingAssetEditorRequest:"
            )
        )
        #expect(
            assets.contains(
                ".task(id: pendingAssetEditorRequest)"
            )
        )
        #expect(
            assets.contains(
                "await Task.yield()"
            )
        )
        #expect(
            assets.contains(
                "intent: .valuation"
            )
        )
        #expect(
            assets.contains(
                "intent: .details"
            )
        )
        #expect(
            assets.contains(
                "onDismiss: finishPendingValuationEditor"
            )
        )
        #expect(
            assets.contains(
                ".consumePendingFinancialReviewEvidenceRoute("
            )
        )
    }

    @Test("Asset editor advanced fields expose a real keyboard-operable button")
    func assetEditorAdvancedFieldsAreAccessible() throws {
        let editor = try source(
            "Sources/Prism/Features/Assets/AssetEditor.swift"
        )
        let normalizedEditor = editor
            .components(
                separatedBy:
                    .whitespacesAndNewlines
            )
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        #expect(!editor.contains("DisclosureGroup("))
        #expect(
            editor.contains(
                "showsAdvanced.toggle()"
            )
        )
        #expect(
            editor.contains(
                ".accessibilityValue("
            )
        )
        #expect(
            normalizedEditor.contains(
                "showsAdvanced ? \"已展开\" : \"已折叠\""
            )
        )
    }

    @Test("Financial health explains status and provides a contextual input action")
    func financialHealthGuidance() throws {
        let analysis = try source("Sources/Prism/Features/Analysis/AnalysisView.swift")
        let metric = try source("Sources/Prism/Features/Analysis/HealthMetricView.swift")
        #expect(analysis.contains("presentation.financialHealthGuidance"))
        #expect(analysis.contains("presentation.financialHealthActionTitle"))
        #expect(analysis.contains("showInputEditor = true"))
        #expect(metric.contains("metric.statusTitle"))
        #expect(!metric.contains("case .neutral: \"待复核\""))
    }

    @Test("Long-term wealth chart defines readable axes and interpretation notes")
    func longTermWealthChartAxes() throws {
        let plans = try source(
            "Sources/Prism/Features/Plans/LongTermWealthView.swift"
        )
        let presentation = try source(
            "Sources/Prism/Features/Analysis/LongTermWealthChartPresentation.swift"
        )
        let combined = plans + presentation
        #expect(plans.contains(".chartXAxis"))
        #expect(plans.contains(".chartYAxis"))
        #expect(combined.contains("longTermChartYearLabel"))
        #expect(combined.contains("longTermChartAmountLabel"))
        #expect(combined.contains("横轴：年份（年龄）"))
        #expect(combined.contains("纵轴：净资产"))
        #expect(combined.contains("名义净资产未扣除通胀"))
        #expect(combined.contains("实际购买力已按情景通胀折算"))
    }

    @Test("Complete local capabilities have one owning workspace")
    func localCapabilityOwnership() throws {
        let analysis = try source(
            "Sources/Prism/Features/Analysis/AnalysisView.swift"
        )
        let cash = try source(
            "Sources/Prism/Features/Plans/CashSafetyPlanningView.swift"
        )
        let wealth = try source(
            "Sources/Prism/Features/Plans/LongTermWealthView.swift"
        )

        #expect(
            analysis.contains(
                "case .summary:"
            )
        )
        #expect(
            analysis.contains(
                "case .localMetrics:"
            )
        )
        #expect(
            analysis.contains(
                "\"返回分析摘要\""
            )
        )
        #expect(
            !analysis.contains(
                "private var cashSafetySection"
            )
        )
        #expect(
            !analysis.contains(
                "private var longTermWealthSection"
            )
        )
        #expect(
            analysis.contains(
                "\"现金安全结论\""
            )
        )
        #expect(
            analysis.contains(
                "\"长期财富资金覆盖\""
            )
        )
        #expect(cash.contains("\"生成预测\""))
        #expect(cash.contains("\"逐账户资金位置\""))
        #expect(
            wealth.contains(
                "\"财富与退休覆盖曲线\""
            )
        )
        #expect(
            wealth.contains("\"逐年结果\"")
        )
    }

    @Test("Settings and analysis disclose the complete reviewed cloud boundary")
    func disclosures() throws {
        let settings = try source("Sources/Prism/Features/Settings/CloudAdvisorSettingsView.swift")
            + (try source("Sources/Prism/Domain/Advisor/CloudAdvisorProvider.swift"))
        let tabs = try source("Sources/Prism/Views/SettingsView.swift")
        let analysis = try source("Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift")
            + (try source("Sources/Prism/Features/Analysis/AdvisorAnalysisPresentation.swift"))

        #expect(
            tabs.contains(
                "case .cloudAdvisor: \"云端解释\""
            )
        )
        for required in [
            "OpenAI Responses API", "DeepSeek Chat Completions API",
            "OpenAIAdvisorConfiguration.requestModelID", "DeepSeekAdvisorConfiguration.requestModelID",
            "store:false", "当前 Mac", "加密保存",
            "https://developers.openai.com/api/docs/guides/your-data",
            "https://cdn.deepseek.com/policies/zh-CN/deepseek-privacy-policy.html",
        ] {
            #expect(settings.contains(required))
        }
        #expect(analysis.contains("匿名账户聚合证据"))
        #expect(analysis.contains("逐账户余额"))
        #expect(analysis.contains("转账明细"))
        #expect(analysis.contains("内部 UUID"))
        #expect(analysis.contains("store:false"))
        #expect(analysis.contains("请求已接收仍可能产生 API 用量"))
        #expect(!settings.contains("OpenAI 完全不保留"))
    }

    @Test("App wiring shares the controller and never auto-generates")
    func manualOnlyWiring() throws {
        let app = try source("Sources/Prism/App/PrismApp.swift")
        let content = try source("Sources/Prism/Views/ContentView.swift")
        let analysis = try source("Sources/Prism/Features/Analysis/AnalysisView.swift")
        let settings = try source("Sources/Prism/Views/SettingsView.swift")

        #expect(content.contains("advisorController"))
        #expect(analysis.contains("AdvisorAnalysisCard"))
        #expect(settings.contains("CloudAdvisorSettingsView"))
        #expect(!app.contains("advisorController?.generate()"))
        #expect(!app.contains("await context.advisorController?.generate()"))
        #expect(!content.contains(".task { await advisorController?.generate()"))
        #expect(!analysis.contains(".task { await advisorController?.generate()"))
    }

    @Test("Cloud control names service, model, state, and explanation scope")
    func cloudExplanationScope() throws {
        let card = try source(
            "Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift"
        )
        let disclosure = try source(
            "Sources/Prism/Features/Analysis/AdvisorAnalysisPresentation.swift"
        )
        for copy in [
            "让云端顾问解释这份分析",
            "当前服务", "当前模型",
        ] {
            #expect(card.contains(copy))
        }
        #expect(
            disclosure.contains(
                "整份拒绝且不保存"
            )
        )
        #expect(
            disclosure.contains(
                "本地分析不受影响"
            )
        )
    }

    @Test("Settings and manual generation share the destination-aware confirmation copy")
    func sharedDestinationConfirmation() throws {
        let settings = try source(
            "Sources/Prism/Features/Settings/CloudAdvisorSettingsView.swift"
        )
        let card = try source(
            "Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift"
        )
        let presentation = try source(
            "Sources/Prism/Features/Analysis/AdvisorAnalysisPresentation.swift"
        )

        for surface in [settings, card] {
            #expect(
                surface.contains(
                    ".providerUseConfirmationDisclosure("
                )
            )
            #expect(
                surface.contains(
                    "controller?.openAIBaseURLString"
                )
            )
        }
        #expect(
            !settings.contains(
                "customBaseURLConfirmationDisclosure"
            )
        )
        #expect(
            settings.contains(
                "AdvisorAnalysisPresentation.privacyDisclosure("
            )
        )
        #expect(
            settings.contains(
                "AdvisorAnalysisPresentation.billingDisclosure("
            )
        )
        for required in [
            "当前配置的云端接收地址",
            "当前 OpenAI Base URL",
            "OpenAI 官方默认 API 地址",
            "不能假定其由 OpenAI 运营",
            "可能是第三方",
            "传输未加密",
            "OpenAI 官方的数据处理和保留政策",
            "API 用量与费用由该地址运营方的规则决定",
        ] {
            #expect(presentation.contains(required))
        }
    }

    @Test("Analysis UI includes only the approved manual action surface")
    func approvedSurface() throws {
        let source = try source("Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift")
            + (try source("Sources/Prism/Features/Analysis/AdvisorReportView.swift"))
        #expect(source.contains("生成分析"))
        #expect(source.contains("取消生成"))
        #expect(source.contains("SettingsLink"))
        #expect(source.contains("仅供财务规划参考"))
        for excluded in ["自动生成", "导出报告", "历史报告", "买入", "卖出", "交易按钮", "资讯联合"] {
            #expect(!source.contains(excluded))
        }
    }

    @Test("Proposal buttons open confirmation without history navigation or direct mutation")
    func deterministicProposalConfirmation() throws {
        let report = try source("Sources/Prism/Features/Analysis/AdvisorReportView.swift")
        let content = try source("Sources/Prism/Views/ContentView.swift")
        let analysis = try source("Sources/Prism/Features/Analysis/AnalysisView.swift")
        let records = try source(
            "Sources/Prism/Features/Reports/RecordsWorkspaceView.swift"
        )
        let resolver = try source("Sources/Prism/Features/Analysis/AdvisorProposalResolver.swift")

        #expect(report.contains("查看确定性计划"))
        #expect(report.contains("数据已变化"))
        #expect(analysis.contains("ActionPlanConfirmationView"))
        #expect(
            records.contains(
                "ActionPlanConfirmationView"
            )
        )
        #expect(
            records.contains(
                "pendingProposal = $0"
            )
        )
        #expect(!content.contains("pendingActionPlanRoute"))
        #expect(!content.contains("selection = .plans"))
        #expect(!resolver.contains("actionPlanHistory"))
        #expect(!report.contains("updateActionPlanTaskStatus"))
    }

    @Test("App wiring never generates when a ledger revision invalidates a report")
    func staleReportDoesNotAutoGenerate() throws {
        let app = try source("Sources/Prism/App/PrismApp.swift")
        let content = try source("Sources/Prism/Views/ContentView.swift")
        let analysis = try source("Sources/Prism/Features/Analysis/AnalysisView.swift")
        #expect(!app.contains("advisorController?.generate()"))
        #expect(!content.contains("advisorController?.generate()"))
        #expect(!analysis.contains("advisorController?.generate()"))
    }

    @Test("Advisor history exposes independent warned exports while CSV remains report-free")
    func advisorExportSurface() throws {
        let controls = try source(
            "Sources/Prism/Features/Analysis/AdvisorReportExportControls.swift"
        )
        let history = try source(
            "Sources/Prism/Features/Analysis/AdvisorReportHistoryView.swift"
        )
        let backup = try source("Sources/Prism/Features/Backup/BackupSettingsView.swift")
        let readable = try source(
            "Sources/Prism/Services/Export/ReadableLedgerExportService.swift"
        )

        for required in [
            "导出单份 Markdown…", "导出单份离线 HTML…", "导出完整历史 JSON…",
            "文件未加密", "账户/机构名称", "敏感财务信息",
            ".fileExporter(", "AdvisorReportMarkdownDocument",
            "AdvisorReportHTMLDocument", "writeHistoryJSON(",
            "ExportSavePanel.destination(",
        ] {
            #expect(controls.contains(required))
        }
        #expect(history.contains("AdvisorReportExportControls("))
        #expect(backup.contains("ReadableLedgerExportService().writeJSON("))
        #expect(backup.contains("enumerateHistoryExportRecords(visit)"))
        #expect(backup.contains("JSON/CSV 均未加密"))
        #expect(backup.contains("JSON 还包含资讯引用"))
        #expect(readable.contains("advisorReportHistory: [AdvisorReportHistoryRecord],"))
        #expect(!readable.contains("advisorReportHistory: [AdvisorReportHistoryRecord] = []"))
        #expect(controls.contains("preparedMarkdownFilename"))
        #expect(controls.contains("preparedHTMLFilename"))
        #expect(!controls.contains("AdvisorReportHistoryJSONDocument"))
        #expect(readable.contains("func csv(snapshot: LedgerSnapshot)"))
        #expect(!controls.contains("PDF"))
        #expect(!controls.contains(".commaSeparatedText"))
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    @Test("Recursive source gates keep automatic scheduling in the controller and UI mutations guarded")
    func recursiveSourceGates() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appending(path: "Sources/Prism")
        let files = try #require(FileManager.default.enumerator(
            at: sources, includingPropertiesForKeys: nil
        )?.allObjects as? [URL]).filter { $0.pathExtension == "swift" }
        let generationHits = try files.flatMap { file -> [AdvisorSourceGate.GenerateCall] in
            let text = try String(contentsOf: file, encoding: .utf8)
            let relativePath = String(file.path.dropFirst(sources.path.count + 1))
            return AdvisorSourceGate.asyncGenerateCalls(in: text).map {
                AdvisorSourceGate.GenerateCall(file: relativePath, callee: $0.callee)
            }
        }
        let allowedGenerationCalls: Set<AdvisorSourceGate.GenerateCall> = [
            AdvisorSourceGate.GenerateCall(
                file: "Features/Analysis/AdvisorAnalysisCard.swift", callee: "controller"
            ),
            AdvisorSourceGate.GenerateCall(
                file: "Features/Analysis/AdvisorAnalysisController.swift", callee: "service"
            ),
        ]
        #expect(generationHits.count == 2)
        for allowed in allowedGenerationCalls {
            #expect(generationHits.count { $0 == allowed } == 1)
        }
        #expect(AdvisorSourceGate.generationCallsAreAllowed(
            generationHits, allowed: allowedGenerationCalls
        ))

        let cardSource = try source(
            "Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift"
        )
        #expect(cardSource.contains("Button(\"手动重试\") { runManualGeneration() }"))
        #expect(cardSource.contains("Button(primaryTitle)"))
        #expect(!cardSource.contains(".task { await controller?.generate()"))

        let confirmationFiles = try files.compactMap { file -> String? in
            let text = try String(contentsOf: file, encoding: .utf8)
            guard !AdvisorSourceGate.confirmationCalls(in: text).isEmpty else { return nil }
            return String(file.path.dropFirst(sources.path.count + 1))
        }
        #expect(confirmationFiles == ["Features/Plans/ActionPlanConfirmationView.swift"])

        let automaticScheduleTokens = [
            "Timer.publish", "scheduledTimer", "Task.sleep", "ContinuousClock"
        ]
        let manualGenerationSurfaceFiles: Set<String> = [
            "PrismApp.swift", "ContentView.swift", "AnalysisView.swift",
            "AdvisorAnalysisCard.swift", "CloudAdvisorSettingsView.swift",
        ]
        for file in files where manualGenerationSurfaceFiles.contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in automaticScheduleTokens {
                #expect(!text.contains(token), "Unexpected automatic schedule in \(file.lastPathComponent)")
            }
        }

        let guardedAdvisorFiles: Set<String> = [
            "AdvisorAnalysisCard.swift",
            "AdvisorAnalysisPresentation.swift",
            "AdvisorProposalResolver.swift",
            "AdvisorReportView.swift",
            "CloudAdvisorSettingsView.swift",
            "AnalysisView.swift",
        ]
        let advisorUIAndResolver = files.filter {
            guardedAdvisorFiles.contains($0.lastPathComponent)
        }
        for file in advisorUIAndResolver {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(
                AdvisorSourceGate.directMutationCalls(in: text).isEmpty,
                "Unexpected mutation in \(file.lastPathComponent)"
            )
        }
    }

    @Test("Gate helpers detect renamed async generators and direct mutations")
    func gateHelperWitnesses() {
        let generationSample = """
        Task { await advisorController?.generate() }
        let value = try await SERVICE.generate()
        try await provider.generate(input)
        func generate() async {}
        """
        #expect(AdvisorSourceGate.asyncGenerateCalls(in: generationSample).map(\.callee) == [
            "advisorController", "SERVICE", "provider",
        ])

        let mutationSample = """
        confirmActionPlan(proposal)
        await repository.save(report)
        store.apply(update)
        store.updateAsset(asset)
        """
        #expect(AdvisorSourceGate.directMutationCalls(in: mutationSample).count == 4)
    }

    @Test("Generation gate rejects duplicate allowlisted tuples and lifecycle calls")
    func generationGateWitnesses() {
        let allowed = AdvisorSourceGate.GenerateCall(
            file: "Features/Analysis/AdvisorAnalysisCard.swift",
            callee: "controller"
        )
        #expect(!AdvisorSourceGate.generationCallsAreAllowed(
            [allowed, allowed], allowed: [allowed]
        ))

        let manualAndTask = """
        Button("生成") { Task { await controller?.generate() } }
        .task { await controller?.generate() }
        """
        #expect(!AdvisorSourceGate.cardGenerationIsManualOnly(manualAndTask))
        for lifecycleOnly in [
            ".task { await controller?.generate() }",
            ".onAppear { Task { await controller?.generate() } }",
            ".onChange(of: revision) { Task { await controller?.generate() } }",
        ] {
            #expect(!AdvisorSourceGate.cardGenerationIsManualOnly(lifecycleOnly))
        }
    }
}

private enum AdvisorSourceGate {
    struct GenerateCall: Hashable {
        let file: String
        let callee: String
    }

    struct Call: Equatable {
        let callee: String
        let utf16Location: Int
    }

    static func asyncGenerateCalls(in source: String) -> [Call] {
        locatedMatches(
            pattern: #"\bawait\s+(?:[A-Za-z_][A-Za-z0-9_]*\s*\.\s*)*([A-Za-z_][A-Za-z0-9_]*)\s*\??\s*\.\s*generate\s*\("#,
            source: source
        ).map { Call(callee: $0.capture, utf16Location: $0.location) }
    }

    static func generationCallsAreAllowed(
        _ calls: [GenerateCall],
        allowed: Set<GenerateCall>
    ) -> Bool {
        guard calls.count == allowed.count else { return false }
        return allowed.allSatisfy { allowedCall in
            calls.count { $0 == allowedCall } == 1
        }
    }

    static func cardGenerationIsManualOnly(_ source: String) -> Bool {
        let calls = asyncGenerateCalls(in: source)
        guard calls.count == 1, let call = calls.first, call.callee == "controller" else {
            return false
        }
        let lifecyclePattern = #"\.(?:task|onAppear|onChange)\b[^\{]*\{"#
        return isInsideClosure(
            at: call.utf16Location,
            introducedBy: #"\bButton\s*\([^\{]*\)\s*\{"#,
            in: source
        ) && !isInsideClosure(
            at: call.utf16Location,
            introducedBy: lifecyclePattern,
            in: source
        )
    }

    static func directMutationCalls(in source: String) -> [String] {
        rawMatches(
            pattern: #"\b(?:confirmActionPlan|updateActionPlanTaskStatus)\s*\(|\b(?:[A-Za-z_][A-Za-z0-9_]*\s*\.\s*)+(?:save|apply)\s*\(|\bstore\s*\.\s*[A-Za-z_][A-Za-z0-9_]*\s*\("#,
            source: source
        )
    }

    static func confirmationCalls(in source: String) -> [String] {
        rawMatches(
            pattern: #"\bawait\s+(?:[A-Za-z_][A-Za-z0-9_]*\s*\.\s*)*store\s*\.\s*confirmActionPlan\s*\("#,
            source: source
        )
    }

    private static func locatedMatches(
        pattern: String,
        source: String
    ) -> [(capture: String, location: Int)] {
        let regex = try! NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..., in: source)
        return regex.matches(in: source, range: range).compactMap {
            guard let capture = Range($0.range(at: 1), in: source) else { return nil }
            return (String(source[capture]), $0.range.location)
        }
    }

    private static func isInsideClosure(
        at location: Int,
        introducedBy pattern: String,
        in source: String
    ) -> Bool {
        let regex = try! NSRegularExpression(pattern: pattern)
        let sourceRange = NSRange(source.startIndex..., in: source)
        let utf16 = Array(source.utf16)
        return regex.matches(in: source, range: sourceRange).contains { match in
            let openingBrace = match.range.location + match.range.length - 1
            guard openingBrace < location,
                  let closingBrace = matchingBrace(after: openingBrace, in: utf16) else {
                return false
            }
            return location < closingBrace
        }
    }

    private static func matchingBrace(after opening: Int, in utf16: [UInt16]) -> Int? {
        var depth = 0
        for index in opening..<utf16.count {
            switch utf16[index] {
            case 123: depth += 1
            case 125:
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
        }
        return nil
    }

    private static func rawMatches(pattern: String, source: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..., in: source)
        return regex.matches(in: source, range: range).compactMap {
            Range($0.range, in: source).map { String(source[$0]) }
        }
    }
}

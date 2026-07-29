import Foundation

enum AdvisorAnalysisPhase: Equatable, Sendable {
    case loading
    case report
    case generating
    case stale
    case failure
    case ready
    case missingKey
}

struct AdvisorAnalysisPresentation: Equatable, Sendable {
    static let privacyDisclosure = privacyDisclosure(for: .openAIResponses)
    static let billingDisclosure = CloudAdvisorProviderID.openAIResponses.billingDisclosure
    static let analysisDisclosure = analysisDisclosure(for: .openAIResponses)
    static let cancellationDisclosure =
        "取消仅停止本地等待，请求已接收仍可能产生 API 用量。"

    static func privacyDisclosure(
        for provider: CloudAdvisorProviderID,
        openAIBaseURLString: String = ""
    ) -> String {
        dataScopeDisclosure(for: provider)
            + providerDataPolicyDisclosure(
                for: provider,
                openAIBaseURLString:
                    openAIBaseURLString
            )
    }

    static func billingDisclosure(
        for provider: CloudAdvisorProviderID,
        openAIBaseURLString: String
    ) -> String {
        guard provider == .openAIResponses,
              normalizedCustomOpenAIBaseURL(
                  from: openAIBaseURLString
              ) != nil else {
            return provider.billingDisclosure
        }
        return "自定义地址的账户归属、API 用量与费用由该地址运营方的规则决定；"
            + "OpenAI 官方账户的计费方式不构成该运营方的费用保证，"
            + "Prism 不代收 API 费用。"
    }

    private static func dataScopeDisclosure(
        for provider: CloudAdvisorProviderID
    ) -> String {
        let destination = provider == .openAIResponses
            ? "当前配置的云端接收地址"
            : provider.shortName
        return "Prism 只向\(destination)发送脱敏结构化财务指标、匿名账户聚合证据，"
            + "以及针对该云端服务经过三重许可复核的有界官方资讯事实；"
            + "不发送资讯 URL、作者、自由文本来源名、许可文本、抓取元数据、资产名称、"
            + "证券代码、交易明细、账户/机构名称、逐账户余额、"
            + "转账明细、金融账号、内部 UUID、备注或本地路径。"
    }

    private static func providerDataPolicyDisclosure(
        for provider: CloudAdvisorProviderID,
        openAIBaseURLString: String
    ) -> String {
        guard provider == .openAIResponses,
              normalizedCustomOpenAIBaseURL(
                  from: openAIBaseURLString
              ) != nil else {
            return provider.privacyDisclosure
        }
        return "Prism 请求仍会携带 store:false，"
            + "但该字段与 OpenAI 官方的数据处理和保留政策"
            + "不构成自定义地址运营方的保证；"
            + "该运营方是否遵守、如何处理及保留数据，以其自身规则为准，"
            + "并且可能与 OpenAI 不同。"
    }

    static func providerUseConfirmationDisclosure(
        for provider: CloudAdvisorProviderID,
        openAIBaseURLString: String
    ) -> String {
        [
            dataScopeDisclosure(for: provider),
            destinationDisclosure(
                for: provider,
                openAIBaseURLString: openAIBaseURLString
            ),
            providerDataPolicyDisclosure(
                for: provider,
                openAIBaseURLString:
                    openAIBaseURLString
            ),
            billingDisclosure(
                for: provider,
                openAIBaseURLString:
                    openAIBaseURLString
            ),
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    }

    static func destinationDisclosure(
        for provider: CloudAdvisorProviderID,
        openAIBaseURLString: String
    ) -> String {
        guard provider == .openAIResponses else { return "" }

        let customBaseURL = normalizedCustomOpenAIBaseURL(
            from: openAIBaseURLString
        )
        let targetBaseURL =
            customBaseURL
            ?? OpenAIAdvisorConfiguration.defaultBaseURL
        let targetText =
            "当前 OpenAI Base URL：\(targetBaseURL.absoluteString)。"

        guard customBaseURL != nil else {
            return targetText
                + "这是 Prism 使用的 OpenAI 官方默认 API 地址，数据接收方为 OpenAI。"
        }

        let operatorBoundary =
            "这是自定义数据接收地址，已离开 Prism 可确认的 OpenAI 官方运营边界；"
            + "不能假定其由 OpenAI 运营，数据接收方是该地址的运营方（可能是第三方），"
            + "Prism 不验证其身份。"
        guard targetBaseURL.scheme?.lowercased() == "http" else {
            return targetText + operatorBoundary
        }
        return targetText
            + operatorBoundary
            + "该地址使用 HTTP，传输未加密；"
            + "API Key 与分析数据可能被网络中的第三方读取或篡改。"
    }

    static func analysisDisclosure(
        for provider: CloudAdvisorProviderID,
        openAIBaseURLString: String = ""
    ) -> String {
        let usesCustomOpenAIEndpoint =
            provider == .openAIResponses
            && normalizedCustomOpenAIBaseURL(
                from: openAIBaseURLString
            ) != nil
        let storageText = if usesCustomOpenAIEndpoint {
            "请求仍携带 store:false，但运营方是否支持及如何处理以其规则为准；"
        } else if provider == .openAIResponses {
            "请求设置 store:false；"
        } else {
            "适用 DeepSeek 数据处理规则；"
        }
        let validationText =
            "响应未通过证据与结构校验时，整份拒绝且不保存；"
        let billingText = usesCustomOpenAIEndpoint
            ? "用量与费用由自定义地址运营方规则决定。"
            : "用量计入你的 \(provider.shortName) 账户。"
        return "发送脱敏结构化财务指标、匿名账户聚合证据与预览中列明数量的合格资讯事实；\(storageText)\(validationText)\(billingText)"
    }

    private static func normalizedCustomOpenAIBaseURL(
        from rawValue: String
    ) -> URL? {
        try? OpenAIAdvisorConfiguration
            .normalizedCustomBaseURL(from: rawValue)
    }

    let phase: AdvisorAnalysisPhase
    let report: AdvisorReportPresentation?
    let isGenerating: Bool
    let canGenerate: Bool
    let canCancel: Bool
    let showsSettings: Bool
    let statusMessage: String?
    let secondaryMessage: String?
    let staleMessage: String?

    static func present(
        keyStatus: AdvisorKeyStatus,
        connectionStatus: AdvisorConnectionStatus,
        generationStatus: AdvisorGenerationStatus,
        latestReport: AdvisorReport?,
        staleMetadata: AdvisorReportMetadata?,
        initializationFailure: String?,
        isPreparing: Bool,
        selectedProvider: CloudAdvisorProviderID? = .openAIResponses,
        ledgerSnapshot: LedgerSnapshot? = nil
    ) -> AdvisorAnalysisPresentation {
        let generating = generationStatus == .generating
        let generationError = generationStatus.failure
        let connectionError = connectionStatus.failure
        let canGenerate = keyStatus == .configured && !generating && !isPreparing

        if let latestReport, let ledgerSnapshot,
           latestReport.sourceLedgerRevision != ledgerSnapshot.revision
            || latestReport.catalog.sourceLedgerRevision != ledgerSnapshot.revision
            || latestReport.catalog.formulaVersion != DeterministicAnalysisReport.formulaVersion {
            let generated = Self.dateFormatter.string(from: latestReport.audit.generatedAt)
            let staleMessage = "旧报告生成于 \(generated) · "
                + "账本修订 \(latestReport.sourceLedgerRevision) · "
                + "当前修订 \(ledgerSnapshot.revision)"
            return AdvisorAnalysisPresentation(
                phase: .stale,
                report: nil,
                isGenerating: generating,
                canGenerate: canGenerate,
                canCancel: generating,
                showsSettings: keyStatus != .configured,
                statusMessage: generating
                    ? "正在生成当前账本的新分析；旧报告已失效。"
                    : "本地报告与当前账本不一致，需要重新生成。",
                secondaryMessage: nil,
                staleMessage: staleMessage
            )
        }

        if let latestReport {
            let showsSettings = keyStatus != .configured
            let reportStatus: String? = if generating {
                "正在生成新分析，完成前会保留上一份已验证报告。"
            } else if keyStatus == .missing {
                "上一份已验证报告仍可查看；重新生成前需要在设置中配置 API Key。"
            } else if keyStatus == .unavailable {
                "上一份已验证报告仍可查看；本地凭据数据库暂时不可用。"
            } else if keyStatus == .failed {
                "上一份已验证报告仍可查看；当前无法读取 API Key。"
            } else {
                generationError.map(message(for:))
            }
            return AdvisorAnalysisPresentation(
                phase: .report,
                report: AdvisorReportPresentation(
                    report: latestReport,
                    ledgerSnapshot: ledgerSnapshot,
                    timeZone: .current
                ),
                isGenerating: generating,
                canGenerate: canGenerate,
                canCancel: generating,
                showsSettings: showsSettings,
                statusMessage: reportStatus,
                secondaryMessage: connectionError.map {
                    "连接测试：\(message(for: $0))"
                },
                staleMessage: nil
            )
        }

        if generating {
            return state(
                .generating,
                keyStatus: keyStatus,
                message: "正在生成财务分析，请保持 Prism 运行。",
                canCancel: true
            )
        }

        if let staleMetadata {
            let generated = Self.dateFormatter.string(from: staleMetadata.generatedAt)
            return AdvisorAnalysisPresentation(
                phase: .stale,
                report: nil,
                isGenerating: false,
                canGenerate: canGenerate,
                canCancel: false,
                showsSettings: keyStatus != .configured,
                statusMessage: "本地报告与当前账本不一致，需要重新生成。",
                secondaryMessage: nil,
                staleMessage: "旧报告生成于 \(generated) · 账本修订 \(staleMetadata.sourceLedgerRevision)"
            )
        }

        if let generationError {
            return state(.failure, keyStatus: keyStatus, message: message(for: generationError))
        }
        if let connectionError {
            return state(
                .failure,
                keyStatus: keyStatus,
                message: "连接测试：\(message(for: connectionError))"
            )
        }
        if let initializationFailure {
            return state(.failure, keyStatus: keyStatus, message: initializationFailure)
        }

        switch keyStatus {
        case .configured:
            return state(
                .ready,
                keyStatus: keyStatus,
                message: "已就绪。由你手动开始生成，Prism 不会在后台自动调用 API。"
            )
        case .missing:
            return state(
                .missingKey,
                keyStatus: keyStatus,
                message: selectedProvider.map {
                    "需要先在设置中保存 \($0.shortName) API Key。"
                } ?? "需要先在设置中选择云端服务。"
            )
        case .loading where isPreparing, .loading:
            return state(.loading, keyStatus: keyStatus, message: "正在准备云端分析服务…")
        case .unavailable:
            return state(
                .failure,
                keyStatus: keyStatus,
                message: "本地凭据数据库暂时不可用，请检查磁盘空间与文件权限后重试。"
            )
        case .failed:
            return state(
                .failure,
                keyStatus: keyStatus,
                message: "无法读取本地凭据数据库，请检查文件权限后重试。"
            )
        }
    }

    static func message(for error: AdvisorUserError) -> String {
        switch error {
        case .providerNotSelected: "尚未选择云端服务，请前往设置。"
        case .providerConfirmationRequired: "首次使用当前云端服务前，需要确认其数据处理与费用说明。"
        case .missingKey: "尚未配置当前云端服务的 API Key，请前往设置。"
        case .invalidKey: "API Key 无效，请在设置中更新后重试。"
        case .permissionDenied: "当前凭证没有所需权限，请检查云端服务账户权限。"
        case .rateLimitedOrQuota: "已达到速率或额度限制，请稍后重试并检查云端服务账户用量。"
        case .timeout:
            "请求超时，本次结果未保存；已有历史报告不变，本地分析不受影响。请检查网络后重试。"
        case .networkUnavailable:
            "网络不可用，本次结果未保存；已有历史报告不变，本地分析不受影响。恢复连接后重试。"
        case .serviceUnavailable:
            "云端服务暂时不可用，本次结果未保存；已有历史报告不变，本地分析不受影响。请稍后重试。"
        case .refusal:
            "云端未生成可用解释，本次结果未保存；已有历史报告不变，本地分析不受影响。可稍后重试。"
        case .incompleteResponse:
            "收到的解释不完整，本次结果未保存；已有历史报告不变，本地分析不受影响。可重新生成。"
        case .invalidResponse:
            "收到的结构不符合安全模板，本次结果未保存；已有历史报告不变，本地分析不受影响。请重新生成或切换云端服务。"
        case .staleData: "生成期间账本已变化，请基于最新账本重新生成。"
        case .secureStorage: "无法安全保存或读取报告，请检查本地存储后重试。"
        case .historyCapacityReached: "报告历史已达到 5,000 份上限；请先手动删除旧报告。"
        case .cancelled: "已取消本次生成。"
        }
    }

    private static func state(
        _ phase: AdvisorAnalysisPhase,
        keyStatus: AdvisorKeyStatus,
        message: String,
        canCancel: Bool = false
    ) -> AdvisorAnalysisPresentation {
        AdvisorAnalysisPresentation(
            phase: phase,
            report: nil,
            isGenerating: phase == .generating,
            canGenerate: keyStatus == .configured && phase != .loading && phase != .generating,
            canCancel: canCancel,
            showsSettings: keyStatus != .configured,
            statusMessage: message,
            secondaryMessage: nil,
            staleMessage: nil
        )
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

struct AdvisorReportPresentation: Codable, Equatable, Sendable {
    let conclusion: AdvisorReportItemPresentation
    let sections: [AdvisorReportSectionPresentation]
    let confidenceText: String
    let generatedAtText: String
    let ledgerRevisionText: String
    let modelText: String
    let accountEvidenceText: String
    let newsCoverageText: String

    var keyMetrics: [String] {
        var seen: Set<String> = []
        let detailSections = sections.filter {
            ![.triggers, .reviewConditions].contains($0.kind)
        }
        let facts = conclusion.evidence
            + detailSections.flatMap(\.items).flatMap(\.evidence)
        return facts.filter { seen.insert($0).inserted }.prefix(8).map { $0 }
    }

    var decisionEvidence: [AdvisorReportItemPresentation] {
        narrativeItems(
            in: [.sourceFacts, .assetRelationships, .support, .advantages]
        )
    }

    var risksAndLimitations: [AdvisorReportItemPresentation] {
        narrativeItems(in: [
            .counterevidence, .risks, .dataGaps, .scenarios, .scenarioInferences,
        ])
    }

    var nextSteps: [AdvisorReportItemPresentation] {
        narrativeItems(in: [.categoryPlans, .triggers, .reviewConditions])
    }

    var impactItems:
        [AdvisorReportItemPresentation]
    {
        risksAndLimitations
    }

    var actionItems:
        [AdvisorReportItemPresentation]
    {
        let plannedActions =
            narrativeItems(in: [.categoryPlans])
        if !plannedActions.isEmpty {
            return plannedActions
        }
        let reviewActions =
            narrativeItems(
                in: [
                    .reviewConditions,
                    .triggers,
                ]
            )
        return reviewActions
    }

    var completionConditions:
        [AdvisorReportItemPresentation]
    {
        narrativeItems(in: [.reviewConditions])
    }

    var reassessmentConditions:
        [AdvisorReportItemPresentation]
    {
        narrativeItems(in: [.triggers])
    }

    private func narrativeItems(
        in kinds: Set<AdvisorReportSectionKind>
    ) -> [AdvisorReportItemPresentation] {
        sections.filter { kinds.contains($0.kind) }
            .flatMap(\.items)
            .map { $0.promotingEvidenceIntoSummary() }
    }

    init(
        report: AdvisorReport,
        ledgerSnapshot: LedgerSnapshot? = nil,
        timeZone: TimeZone = .current
    ) {
        let preparedProposal = ledgerSnapshot.map {
            AdvisorProposalResolver.prepare(
                ledger: $0,
                generatedAt: report.audit.generatedAt,
                timeZone: timeZone
            )
        }
        conclusion = AdvisorReportItemPresentation(
            id: report.conclusion.id,
            text: report.conclusion.text
        ).promotingEvidenceIntoSummary()
        let newsByID = Dictionary(uniqueKeysWithValues: report.newsEvidence.map { ($0.id, $0) })
        let sourceFacts = Self.statements(in: report, template: .newsSourceFact)
        let relationships = Self.statements(in: report, template: .newsAssetRelationship)
        let inferences = Self.statements(in: report, template: .newsScenarioInference)
        sections = [
            .statements(
                .sourceFacts,
                "来源事实",
                symbol: "newspaper",
                values: sourceFacts,
                newsByID: newsByID
            ),
            .statements(
                .assetRelationships,
                "资产关系",
                symbol: "link",
                values: relationships,
                newsByID: newsByID
            ),
            .statements(
                .scenarioInferences,
                "情景推断（可能性）",
                symbol: "arrow.triangle.branch",
                values: inferences,
                newsByID: newsByID
            ),
            .statements(
                .support,
                "支持证据",
                symbol: "checkmark.seal",
                values: Self.financial(report.support),
                newsByID: newsByID
            ),
            .statements(
                .counterevidence,
                "反证",
                symbol: "arrow.triangle.branch",
                values: Self.financial(report.counterevidence),
                newsByID: newsByID
            ),
            .statements(
                .advantages,
                "优势",
                symbol: "checkmark.circle",
                values: Self.financial(report.advantages),
                newsByID: newsByID
            ),
            .statements(
                .risks,
                "风险",
                symbol: "exclamationmark.triangle",
                values: Self.financial(report.risks),
                newsByID: newsByID
            ),
            .statements(
                .dataGaps,
                "数据缺口",
                symbol: "questionmark.diamond",
                values: report.dataGaps,
                newsByID: newsByID
            ),
            AdvisorReportSectionPresentation(
                kind: .scenarios,
                title: "情景",
                symbolName: "chart.line.downtrend.xyaxis",
                items: report.scenarios.map {
                    AdvisorReportItemPresentation(id: $0.id, text: $0.text)
                }
            ),
            AdvisorReportSectionPresentation(
                kind: .categoryPlans,
                title: "类别计划",
                symbolName: "checklist",
                items: report.plans.map { plan in
                    AdvisorReportItemPresentation(
                        id: plan.id,
                        text: plan.text,
                        proposalTaskID: plan.proposalTaskID,
                        deterministicProposal: preparedProposal.flatMap { prepared in
                            AdvisorProposalResolver.resolve(
                                proposalTaskID: plan.proposalTaskID,
                                prepared: prepared
                            )
                        }
                    )
                }
            ),
            .statements(.triggers, "触发条件", symbol: "bell.badge", values: report.triggers),
            .statements(
                .reviewConditions,
                "复核条件",
                symbol: "arrow.clockwise.circle",
                values: report.reviewConditions
            ),
        ].filter { !$0.items.isEmpty }
        confidenceText = "置信度 \(Int((report.confidence * 100).rounded()))%"
        generatedAtText = "生成于 \(Self.dateFormatter.string(from: report.audit.generatedAt))"
        ledgerRevisionText = "账本修订 \(report.sourceLedgerRevision)"
        let providerName = CloudAdvisorProviderID(rawValue: report.audit.providerID)?.shortName
            ?? report.audit.providerID
        let sourceText = report.audit.generationSource == .localValidatedFallback
            ? " · 本地安全回退"
            : ""
        modelText = "\(providerName) · 模型 \(report.audit.responseModelID)\(sourceText)"
        accountEvidenceText = switch report.labelSnapshot.availability {
        case .available:
            "匿名账户聚合证据覆盖完整；可读账户与机构名称只在本地恢复，并已保存为生成时名称快照。"
        case .insufficientCoverage:
            "账户估值或汇率覆盖不足；报告只呈现已覆盖的匿名聚合事实，不推断完整账户集中度。"
        case .noAccountData:
            "当前账本没有活跃账户；报告未解析账户身份，也未生成账户集中度洞察。"
        case .notRecorded:
            "此报告生成时未记录账户名称快照；不会从当前账本补写历史名称。"
        }
        newsCoverageText = switch report.newsCoverage.status {
        case .included:
            Self.includedNewsCoverageText(
                report.newsCoverage,
                citedCount: report.newsEvidence.count
            )
        case .noBrief: "生成时没有可复用的北京时间当天每日简报；本报告仅使用财务证据。"
        case .noEligibleNews:
            "生成时许可过滤或字节预算后没有合格资讯；本报告仅使用财务证据。\(Self.newsCoverageGapText(report.newsCoverage))"
        case .unavailable: "生成时资讯读取失败；资讯故障未阻塞财务分析，本报告仅使用财务证据。"
        }
    }

    private static func includedNewsCoverageText(
        _ coverage: AdvisorNewsCoverage,
        citedCount: Int
    ) -> String {
        let gapText = newsCoverageGapText(coverage)
        return "本报告发送了 \(coverage.selectedCount) 条合格资讯事实，并实际引用 \(citedCount) 条；来源名称与链接仅在本地报告中恢复。\(gapText)"
    }

    private static func newsCoverageGapText(_ coverage: AdvisorNewsCoverage) -> String {
        var gaps: [String] = []
        if coverage.permissionExcludedCount > 0 {
            gaps.append("许可排除 \(coverage.permissionExcludedCount) 条")
        }
        if coverage.byteBudgetExcludedCount > 0 {
            gaps.append("字节预算排除 \(coverage.byteBudgetExcludedCount) 条")
        }
        if coverage.truncatedItemCount > 0 {
            gaps.append("文本截断 \(coverage.truncatedItemCount) 条")
        }
        if coverage.relationshipGapCount > 0 {
            gaps.append("关系覆盖不足 \(coverage.relationshipGapCount) 条")
        }
        if coverage.failedSourceCount > 0 {
            gaps.append("来源失败 \(coverage.failedSourceCount) 个")
        }
        return gaps.isEmpty ? "" : " 覆盖缺口：\(gaps.joined(separator: "、"))。"
    }

    private static func statements(
        in report: AdvisorReport,
        template: AdvisorStatementTemplateID
    ) -> [AdvisorCitedStatement] {
        var statements: [AdvisorCitedStatement] = [report.conclusion]
        statements.append(contentsOf: report.support)
        statements.append(contentsOf: report.counterevidence)
        statements.append(contentsOf: report.advantages)
        statements.append(contentsOf: report.risks)
        statements.append(contentsOf: report.dataGaps)
        statements.append(contentsOf: report.triggers)
        statements.append(contentsOf: report.reviewConditions)
        return statements.filter { $0.templateID == template }
    }

    private static func financial(
        _ values: [AdvisorCitedStatement]
    ) -> [AdvisorCitedStatement] {
        values.filter {
            ![.newsSourceFact, .newsAssetRelationship, .newsScenarioInference]
                .contains($0.templateID)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

enum AdvisorReportSectionKind: String, Codable, Equatable, Sendable {
    case support
    case counterevidence
    case advantages
    case risks
    case dataGaps
    case scenarios
    case categoryPlans
    case triggers
    case reviewConditions
    case sourceFacts
    case assetRelationships
    case scenarioInferences
}

struct AdvisorInputDisclosurePresentation: Equatable, Sendable {
    let title = "固定结构化字段范围（本地预览）"
    let groups = AdvisorAnalysisInputDisclosure.groups
    let valueDisclosure = AdvisorAnalysisInputDisclosure.valueDisclosure
    let releaseBoundaryDisclosure = AdvisorAnalysisInputDisclosure.releaseBoundaryDisclosure
    let privacyText = "0 个资讯 URL、作者、自由文本来源名、许可文本、抓取元数据、"
        + "资产名称、证券代码、账户/机构名称、逐账户余额、"
        + "转账明细、金融账号、内部 UUID、备注或路径。"
}

struct AdvisorReportSectionPresentation: Codable, Equatable, Sendable, Identifiable {
    let kind: AdvisorReportSectionKind
    let title: String
    let symbolName: String
    let items: [AdvisorReportItemPresentation]
    var id: String { title }

    static func statements(
        _ kind: AdvisorReportSectionKind,
        _ title: String,
        symbol: String,
        values: [AdvisorCitedStatement],
        newsByID: [String: AdvisorReportNewsEvidenceSnapshot] = [:]
    ) -> AdvisorReportSectionPresentation {
        AdvisorReportSectionPresentation(
            kind: kind,
            title: title,
            symbolName: symbol,
            items: values.map {
                AdvisorReportItemPresentation(
                    id: $0.id,
                    text: $0.text,
                    newsCitations: $0.officialNewsItemIDs.compactMap { newsByID[$0] }
                )
            }
        )
    }
}

struct AdvisorReportItemPresentation: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let summary: String
    let evidence: [String]
    let proposalTaskID: String?
    let deterministicProposal: ActionPlanProposal?
    let newsCitations: [AdvisorNewsCitationPresentation]

    init(
        id: String,
        text: String,
        proposalTaskID: String? = nil,
        deterministicProposal: ActionPlanProposal? = nil,
        newsCitations: [AdvisorReportNewsEvidenceSnapshot] = []
    ) {
        self.id = id
        self.proposalTaskID = proposalTaskID
        self.deterministicProposal = deterministicProposal
        self.newsCitations = newsCitations.map(AdvisorNewsCitationPresentation.init)
        let marker = " 依据："
        guard let range = text.range(of: marker) else {
            summary = text
            evidence = []
            return
        }
        summary = String(text[..<range.lowerBound])
        evidence = text[range.upperBound...]
            .trimmingCharacters(in: CharacterSet(charactersIn: "。"))
            .split(separator: "；")
            .map(String.init)
    }

    private init(
        id: String,
        summary: String,
        evidence: [String],
        proposalTaskID: String?,
        deterministicProposal: ActionPlanProposal?,
        newsCitations: [AdvisorNewsCitationPresentation]
    ) {
        self.id = id
        self.summary = summary
        self.evidence = evidence
        self.proposalTaskID = proposalTaskID
        self.deterministicProposal = deterministicProposal
        self.newsCitations = newsCitations
    }

    func promotingEvidenceIntoSummary() -> AdvisorReportItemPresentation {
        let leadingFacts = evidence.prefix(3).map(Self.declarativeFact).joined(separator: "；")
        guard !leadingFacts.isEmpty else { return self }
        return AdvisorReportItemPresentation(
            id: id,
            summary: "\(leadingFacts)。\(summary)",
            evidence: evidence,
            proposalTaskID: proposalTaskID,
            deterministicProposal: deterministicProposal,
            newsCitations: newsCitations
        )
    }

    private static func declarativeFact(_ value: String) -> String {
        guard let separator = value.firstIndex(of: "：") else { return value }
        let label = value[..<separator]
        let fact = value[value.index(after: separator)...]
        return "\(label)为 \(fact)"
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, summary, evidence, proposalTaskID, newsCitations
    }

    init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "history.presentation.item"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        summary = try values.decode(String.self, forKey: .summary)
        evidence = try values.decode([String].self, forKey: .evidence)
        proposalTaskID = try values.decodeIfPresent(String.self, forKey: .proposalTaskID)
        newsCitations = try values.decode(
            [AdvisorNewsCitationPresentation].self,
            forKey: .newsCitations
        )
        deterministicProposal = nil
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(summary, forKey: .summary)
        try values.encode(evidence, forKey: .evidence)
        try values.encodeIfPresent(proposalTaskID, forKey: .proposalTaskID)
        if proposalTaskID == nil { try values.encodeNil(forKey: .proposalTaskID) }
        try values.encode(newsCitations, forKey: .newsCitations)
    }
}

struct AdvisorNewsCitationPresentation: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let sourceName: String
    let attributionText: String
    let publishedAtText: String
    let originalURL: URL

    init(_ evidence: AdvisorReportNewsEvidenceSnapshot) {
        id = evidence.id
        title = evidence.cloudFact.title
        sourceName = evidence.sourceName
        attributionText = evidence.attributionText
        publishedAtText = Self.dateFormatter.string(from: evidence.cloudFact.publishedAt)
        originalURL = evidence.originalURL
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

private extension AdvisorGenerationStatus {
    var failure: AdvisorUserError? {
        guard case .failed(let error) = self else { return nil }
        return error
    }
}

private extension AdvisorConnectionStatus {
    var failure: AdvisorUserError? {
        guard case .failed(let error) = self else { return nil }
        return error
    }
}

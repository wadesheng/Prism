import SwiftUI

struct AdvisorAnalysisCard: View {
    let controller: AdvisorAnalysisController?
    let initializationFailureMessage: String?
    let isPreparing: Bool
    let ledgerSnapshot: LedgerSnapshot
    let retryInitialization: () async -> Void
    let openAdvisorRecords: () -> Void
    @State private var showsProviderUseConfirmation = false

    var body: some View {
        let presentation = makePresentation()
        return content(presentation)
    }

    private func content(_ presentation: AdvisorAnalysisPresentation) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            controlPanel(presentation)

            if presentation.phase == .report, let report = presentation.report {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(
                            "最近一次云端解释",
                            systemImage:
                                "doc.text.magnifyingglass"
                        )
                            .font(.title3.weight(.semibold))
                        Spacer()
                        Label("已验证", systemImage: "checkmark.shield.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                    Text(report.conclusion.summary)
                        .font(.callout)
                        .fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                    HStack(spacing: 10) {
                        Text(report.modelText)
                        Text(report.generatedAtText)
                        Text(report.ledgerRevisionText)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Button {
                        openAdvisorRecords()
                    } label: {
                        Label(
                            "在记录中查看完整报告",
                            systemImage:
                                "arrow.up.right.square"
                        )
                    }
                    .buttonStyle(.bordered)
                }
                .padding(18)
                .analysisSurface()
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                Text("仅供财务规划参考，不构成投资、法律或税务建议。所有行动都应由你独立复核和决定。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .task(id: ledgerSnapshot.revision) {
            await controller?.refreshPreview()
        }
        .confirmationDialog(
            "确认使用 \(controller?.selectedProvider?.shortName ?? "当前云端服务")？",
            isPresented: $showsProviderUseConfirmation,
            titleVisibility: .visible
        ) {
            Button("确认发送并承担 API 费用") {
                guard controller?.confirmCurrentProviderUse() == true else { return }
                startManualGeneration()
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let provider = controller?.selectedProvider {
                Text(
                    AdvisorAnalysisPresentation
                        .providerUseConfirmationDisclosure(
                            for: provider,
                            openAIBaseURLString:
                                controller?.openAIBaseURLString
                                ?? ""
                        )
                )
            }
        }
    }

    private func controlPanel(_ presentation: AdvisorAnalysisPresentation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(
                        "让云端顾问解释这份分析",
                        systemImage: "wand.and.stars"
                    )
                        .font(.title3.weight(.semibold))
                    Text(controller?.selectedProvider.map {
                        "当前服务 \($0.shortName) · 当前模型 \($0.modelID)"
                    } ?? "当前服务尚未选择")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("手动请求 · 每日任务")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if let message = presentation.statusMessage {
                statusBanner(
                    message,
                    symbol: statusSymbol(presentation),
                    color: statusColor(presentation)
                )
            }
            if let message = presentation.secondaryMessage {
                statusBanner(message, symbol: "network.slash", color: .orange)
            }
            if let message = presentation.staleMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            dailyAutomationStatus
            phaseContent(presentation)
        }
        .padding(18)
        .analysisSurface()
    }

    @ViewBuilder private var dailyAutomationStatus: some View {
        if let controller, controller.dailyAnalysisPreferences?.isEnabled == true {
            let record = controller.dailyExecutionStatus
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: dailyStatusSymbol(record?.status))
                VStack(alignment: .leading, spacing: 2) {
                    Text("每日自动分析 · \(dailyStatusTitle(record?.status))")
                        .font(.callout.weight(.semibold))
                    Text(dailyStatusDetail(record))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if record?.status == .failed {
                    Button("手动重试") { runManualGeneration() }
                    .disabled(controller.generationStatus == .generating)
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private func dailyStatusTitle(_ status: AdvisorDailyExecutionStatus?) -> String {
        switch status {
        case .waiting, nil: "等待执行"
        case .running: "生成中"
        case .completed: "已完成"
        case .skipped: "已跳过"
        case .failed: "失败"
        }
    }

    private func dailyStatusSymbol(_ status: AdvisorDailyExecutionStatus?) -> String {
        switch status {
        case .waiting, nil: "clock"
        case .running: "arrow.triangle.2.circlepath"
        case .completed: "checkmark.circle.fill"
        case .skipped: "forward.end.circle"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private func dailyStatusDetail(_ record: AdvisorDailyExecutionRecord?) -> String {
        guard let record else { return "等待北京时间计划时点；不会追补过去日期。" }
        switch record.status {
        case .waiting: return "等待北京时间计划时点；不会追补过去日期。"
        case .running: return "正在执行当天唯一一次请求。"
        case .completed: return record.origin == .manual
            ? "今天的手动报告已满足每日任务。" : "今天的自动报告已保存到历史。"
        case .skipped: return "今天已有成功的手动报告，因此未发送自动请求。"
        case .failed:
            let reason = switch record.errorCode {
            case .credentialUnavailable: "API Key 不可用"
            case .providerUnavailable: "当前云端服务或网络暂时不可用"
            case .storageUnavailable: "本地执行状态或报告历史不可用"
            case .cancelled: "当天请求已取消"
            case .interrupted: "上次运行在完成前中断"
            case .invalidResponse: "响应未通过完整性或安全校验"
            case .authorizationUnavailable: "每日自动分析授权不可用"
            case .manualReportCompleted: "当天已有手动报告"
            case nil: "原因未记录"
            }
            return "\(reason)。今天不会自动重试；如需再次发送，请明确选择手动重试。"
        }
    }

    @ViewBuilder private func phaseContent(
        _ presentation: AdvisorAnalysisPresentation
    ) -> some View {
        switch presentation.phase {
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("正在检查凭证和本地报告…")
                    .foregroundStyle(.secondary)
            }
        case .report:
            actionRow(
                primaryTitle: "重新生成",
                showsSettings: presentation.showsSettings,
                presentation: presentation
            )
        case .generating:
            HStack(spacing: 12) {
                ProgressView()
                VStack(alignment: .leading, spacing: 3) {
                    Text("正在生成分析")
                        .font(.headline)
                    Text("只有通过结构校验的完整报告才会写入本地历史。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    cancelButton
                    Text(AdvisorAnalysisPresentation.cancellationDisclosure)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        case .stale, .failure, .ready:
            actionRow(
                primaryTitle: "生成分析",
                showsSettings: !presentation.canGenerate,
                presentation: presentation
            )
        case .missingKey:
            HStack {
                SettingsLink {
                    Label("打开设置", systemImage: "gearshape")
                }
                .buttonStyle(.borderedProminent)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        SettingsNavigationRouter
                            .request(.cloudAdvisor)
                    }
                )
                Text(controller?.selectedProvider == nil
                    ? "选择云端服务并保存 API Key 后返回此处手动生成。"
                    : "保存 API Key 后返回此处手动生成。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func actionRow(
        primaryTitle: String,
        showsSettings: Bool,
        presentation: AdvisorAnalysisPresentation
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(primaryTitle) {
                    runManualGeneration()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(
                    !presentation.canGenerate || controller == nil
                        || controller?.isDeletingHistory == true
                )

                if presentation.canCancel {
                    cancelButton
                }
                if showsSettings {
                    SettingsLink {
                        Text("检查云分析设置")
                    }
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            SettingsNavigationRouter
                                .request(.cloudAdvisor)
                        }
                    )
                }
                if controller == nil && !isPreparing {
                    Button("重试初始化") { Task { await retryInitialization() } }
                }
                Spacer()
            }
            Text(controller?.selectedProvider.map {
                AdvisorAnalysisPresentation.analysisDisclosure(
                    for: $0,
                    openAIBaseURLString:
                        controller?.openAIBaseURLString
                        ?? ""
                )
            } ?? "先在设置中选择云端服务。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if presentation.canCancel {
                Text(AdvisorAnalysisPresentation.cancellationDisclosure)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if presentation.canGenerate {
                inputDisclosure
            }
        }
    }

    private var inputDisclosure: some View {
        let scope = AdvisorInputDisclosurePresentation()
        return VStack(alignment: .leading, spacing: 4) {
            Label("固定结构化字段范围（本地预览）", systemImage: "list.bullet.rectangle")
                .font(.caption.weight(.semibold))
            Text(scope.valueDisclosure)
            Text(scope.releaseBoundaryDisclosure)
            Text(newsPreviewText)
                .fontWeight(.semibold)
            Text("包含的数据类别：\(scope.groups.map(\.title).joined(separator: "、"))。")
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("查看隐私边界") {
                Text(scope.privacyText)
                    .padding(.top, 3)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
    }

    private var newsPreviewText: String {
        guard let preview = controller?.analysisPreview else {
            return "本次将发送 0 条资讯事实；资讯预览尚未就绪。"
        }
        let detail: String = switch preview.newsCoverage.status {
        case .included:
            includedNewsCoverageDetail(preview.newsCoverage)
        case .noBrief: "没有可复用的当天每日简报，将生成纯财务报告。"
        case .noEligibleNews:
            "许可过滤后为空，将生成纯财务报告。\(newsCoverageGapText(preview.newsCoverage))"
        case .unavailable: "资讯读取失败，将生成纯财务报告。"
        }
        return "本次将发送 \(preview.newsItemCount) 条资讯事实；\(detail)"
    }

    private func includedNewsCoverageDetail(_ coverage: AdvisorNewsCoverage) -> String {
        let gapText = newsCoverageGapText(coverage)
        return gapText.isEmpty
            ? "均来自北京时间当天的每日简报。"
            : "覆盖缺口：\(gapText)"
    }

    private func newsCoverageGapText(_ coverage: AdvisorNewsCoverage) -> String {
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
        return gaps.isEmpty ? "" : "\(gaps.joined(separator: "、"))。"
    }

    private var cancelButton: some View {
        Button("取消生成", role: .cancel) {
            Task { await controller?.cancelGeneration() }
        }
    }

    private func runManualGeneration() {
        guard let controller else { return }
        guard controller.hasCurrentProviderUseConfirmation else {
            showsProviderUseConfirmation = true
            return
        }
        startManualGeneration()
    }

    private func startManualGeneration() {
        Task { await controller?.generate() }
    }

    private func statusBanner(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }

    private func makePresentation() -> AdvisorAnalysisPresentation {
        guard let controller else {
            return .present(
                keyStatus: .loading,
                connectionStatus: .idle,
                generationStatus: .idle,
                latestReport: nil,
                staleMetadata: nil,
                initializationFailure: initializationFailureMessage,
                isPreparing: isPreparing,
                selectedProvider: nil,
                ledgerSnapshot: ledgerSnapshot
            )
        }
        return .present(
            keyStatus: controller.keyStatus,
            connectionStatus: controller.connectionStatus,
            generationStatus: controller.generationStatus,
            latestReport: controller.latestReport,
            staleMetadata: controller.staleMetadata,
            initializationFailure: initializationFailureMessage,
            isPreparing: isPreparing,
            selectedProvider: controller.selectedProvider,
            ledgerSnapshot: ledgerSnapshot
        )
    }

    private func statusSymbol(_ presentation: AdvisorAnalysisPresentation) -> String {
        switch presentation.phase {
        case .report: presentation.isGenerating ? "arrow.triangle.2.circlepath" : "checkmark.circle"
        case .ready: "checkmark.circle"
        case .missingKey: "key.slash"
        case .stale: "clock.badge.exclamationmark"
        case .failure: "exclamationmark.triangle"
        case .loading, .generating: "clock"
        }
    }

    private func statusColor(_ presentation: AdvisorAnalysisPresentation) -> Color {
        switch presentation.phase {
        case .report, .ready:
            presentation.isGenerating ? .accentColor
                : presentation.showsSettings ? .orange : .green
        case .failure: .red
        case .stale, .missingKey: .orange
        case .loading, .generating: .secondary
        }
    }
}

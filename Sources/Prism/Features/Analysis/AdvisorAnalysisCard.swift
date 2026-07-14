import SwiftUI

struct AdvisorAnalysisCard: View {
    let controller: AdvisorAnalysisController?
    let initializationFailureMessage: String?
    let isPreparing: Bool
    let ledgerSnapshot: LedgerSnapshot
    let historySearchText: String
    let retryInitialization: () async -> Void
    let openDeterministicProposal: (ActionPlanProposal) -> Void

    var body: some View {
        let presentation = makePresentation()
        return content(presentation)
    }

    private func content(_ presentation: AdvisorAnalysisPresentation) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("OpenAI 财务分析", systemImage: "wand.and.stars")
                        .font(.title3.weight(.semibold))
                    Text("手动生成 · 结构化校验 · 本地确定性展示")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if presentation.phase == .report {
                    Label("已验证", systemImage: "checkmark.shield.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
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

            phaseContent(presentation)

            if let controller {
                Divider()
                AdvisorReportHistoryView(
                    controller: controller,
                    searchText: historySearchText,
                    openDeterministicProposal: openDeterministicProposal
                )
            }

            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                Text("仅供财务规划参考，不构成投资、法律或税务建议。所有行动都应由你独立复核和决定。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .analysisSurface()
        .task(id: ledgerSnapshot.revision) {
            await controller?.refreshPreview()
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
            if let report = presentation.report {
                actionRow(
                    primaryTitle: "重新生成",
                    showsSettings: presentation.showsSettings,
                    presentation: presentation
                )
                AdvisorReportView(
                    report: report,
                    openDeterministicProposal: openDeterministicProposal
                )
            }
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
                Text("保存 API Key 后返回此处手动生成。")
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
                    Task { await controller?.generate() }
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
                        Text("检查 OpenAI 设置")
                    }
                }
                if controller == nil && !isPreparing {
                    Button("重试初始化") { Task { await retryInitialization() } }
                }
                Spacer()
            }
            Text(AdvisorAnalysisPresentation.analysisDisclosure)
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
            ForEach(scope.groups) { group in
                DisclosureGroup(group.title) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.fieldPaths.joined(separator: " · "))
                        if !group.approvedIdentifiers.isEmpty {
                            Text("允许的匿名指标 ID：\(group.approvedIdentifiers.joined(separator: " · "))")
                        }
                    }
                    .padding(.top, 3)
                }
            }
            Text(scope.privacyText)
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
        case .noBrief: "没有可复用的当天 Daily Brief，将生成纯财务报告。"
        case .noEligibleNews:
            "许可过滤后为空，将生成纯财务报告。\(newsCoverageGapText(preview.newsCoverage))"
        case .unavailable: "资讯读取失败，将生成纯财务报告。"
        }
        return "本次将发送 \(preview.newsItemCount) 条资讯事实；\(detail)"
    }

    private func includedNewsCoverageDetail(_ coverage: AdvisorNewsCoverage) -> String {
        let gapText = newsCoverageGapText(coverage)
        return gapText.isEmpty
            ? "均来自北京时间当天的 Daily Brief。"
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

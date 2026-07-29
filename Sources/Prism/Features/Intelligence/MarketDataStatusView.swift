import SwiftUI

extension MarketDataOverallStatus {
    var systemImage: String {
        switch self {
        case .available:
            "checkmark.circle.fill"
        case .partial:
            "circle.lefthalf.filled"
        case .stale:
            "clock.badge.exclamationmark"
        case .unavailable:
            "wifi.slash"
        case .unlicensed:
            "lock.trianglebadge.exclamationmark"
        }
    }

    var color: Color {
        switch self {
        case .available: .green
        case .partial, .stale: .orange
        case .unavailable: .secondary
        case .unlicensed: .red
        }
    }
}

struct MarketDataStatusView: View {
    let controller: MarketDataController?
    let failureMessage: String?
    let retry: (() async -> Void)?

    var body: some View {
        Group {
            if let controller, let presentation = controller.presentation {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        summaryCard(presentation, controller: controller)
                        if presentation.rows.isEmpty {
                            ContentUnavailableView(
                                "无需行情数据",
                                systemImage: "checkmark.circle",
                                description: Text("当前没有已映射持仓或跨币种换算需求。")
                            )
                            .frame(maxWidth: .infinity, minHeight: 300)
                        } else {
                            ForEach(presentation.rows) { row in
                                statusCard(row)
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 920)
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 12) {
                    ContentUnavailableView(
                        failureMessage == nil ? "正在准备行情服务" : "行情服务不可用",
                        systemImage: failureMessage == nil
                            ? "chart.line.uptrend.xyaxis"
                            : "exclamationmark.triangle",
                        description: Text(
                            failureMessage
                                ?? "本地账本保持可用；行情缓存与行情服务正在初始化。"
                        )
                    )
                    if failureMessage != nil, let retry {
                        Button("重试初始化") {
                            Task { await retry() }
                        }
                    }
                }
            }
        }
        .navigationTitle("持仓情报")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await controller?.refresh() }
                } label: {
                    Label("刷新行情", systemImage: "arrow.clockwise")
                }
                .disabled(controller == nil || controller?.isRefreshing == true)
                .help("仅刷新与当前持仓和报告币种有关的数据")
            }
        }
    }

    private func summaryCard(
        _ presentation: MarketDataPresentation,
        controller: MarketDataController
    ) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: presentation.overallStatus.systemImage)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(presentation.overallStatus.color)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(presentation.overallStatus.title)
                        .font(.title2.weight(.semibold))
                    if presentation.overallStatus == .unlicensed {
                        Text("未授权")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.red.opacity(0.12), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }
                Text(presentation.summary)
                    .foregroundStyle(.secondary)
                if let generatedAt = presentation.generatedAt {
                    Text("最近检查：\(generatedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                if let error = controller.lastErrorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            if controller.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func statusCard(_ row: MarketDataStatusRow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title)
                        .font(.headline)
                    Text(row.relation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Label(row.status.title, systemImage: row.status.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(row.status.color)
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 7) {
                detailRow("来源", row.sourceName ?? "无可用来源")
                detailRow("市场时间", formatted(row.marketTime))
                detailRow("获取时间", formatted(row.retrievedAt))
                detailRow("数据年龄", ageText(row.age))
                detailRow("许可证", row.licenseID ?? "未提供")
                if let failure = row.failure {
                    detailRow("失败原因", failure.userFacingTitle)
                }
                if row.isDelayed == true {
                    detailRow(
                        "延迟",
                        row.delaySeconds.map { "约 \($0 / 60) 分钟" } ?? "行情服务标记为延迟"
                    )
                }
            }
            .font(.caption)

            if let termsURL = row.termsURL {
                Link(destination: termsURL) {
                    Label("查看数据来源条款", systemImage: "arrow.up.right.square")
                }
                .font(.caption)
            }
        }
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
        }
    }

    private func formatted(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .standard) ?? "—"
    }

    private func ageText(_ age: TimeInterval?) -> String {
        guard let age else { return "—" }
        if age < 60 { return "不到 1 分钟" }
        if age < 3_600 { return "约 \(Int(age / 60)) 分钟" }
        return "约 \(Int(age / 3_600)) 小时"
    }
}

private extension ProviderError {
    var userFacingTitle: String {
        switch self {
        case .timeout: "请求超时"
        case .rateLimited: "行情服务限流"
        case .unauthorized: "API Key 缺失或无效"
        case .licenseNotPermitted: "缺少商业展示授权"
        case .malformedResponse: "行情服务响应无法验证"
        case .unsupportedInstrument: "行情服务不支持该标的"
        case .cancelled: "请求已取消"
        case .batchTooLarge: "请求批次过大"
        case .transportUnavailable: "网络不可用"
        case .serviceUnavailable: "行情服务不可用"
        }
    }
}

extension MarketDataOverallStatus {
    var title: String {
        switch self {
        case .available: "行情可用"
        case .partial: "部分行情可用"
        case .stale: "仅有过期缓存"
        case .unavailable: "行情不可用"
        case .unlicensed: "报价服务未获商业授权"
        }
    }
}

private extension MarketDataRowStatus {
    var title: String {
        switch self {
        case .fresh: "实时可用"
        case .delayed: "延迟可用"
        case .stale: "过期缓存"
        case .unavailable: "不可用"
        case .unlicensed: "未授权"
        }
    }

    var systemImage: String {
        switch self {
        case .fresh: "checkmark.circle.fill"
        case .delayed: "clock.fill"
        case .stale: "clock.badge.exclamationmark"
        case .unavailable: "wifi.slash"
        case .unlicensed: "lock.fill"
        }
    }

    var color: Color {
        switch self {
        case .fresh: .green
        case .delayed, .stale: .orange
        case .unavailable: .secondary
        case .unlicensed: .red
        }
    }
}

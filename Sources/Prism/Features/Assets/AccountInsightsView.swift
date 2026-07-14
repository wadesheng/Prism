import SwiftUI

private enum AccountInsightDimension: String, CaseIterable {
    case institution = "机构"
    case accountType = "账户类型"
    case purpose = "主要用途"
    case account = "账户"
}

private struct AccountInsightDistributionRow: Identifiable {
    let id: String
    let title: String
    let countText: String
    let valueShare: AccountInsightValueShare
}

private struct AccountCashPositionRow: Identifiable {
    let id: UUID
    let accountName: String
    let cashValue: Money
    let cashShare: Decimal?
    let target: Money?
    let status: String
}

private enum AccountInsightsCalculation {
    case available(AccountDistributionReport, [AccountCashPosition])
    case unavailable
}

struct AccountInsightsView: View {
    let snapshot: LedgerSnapshot
    private let calculation: AccountInsightsCalculation
    @State private var dimension: AccountInsightDimension = .institution
    @Environment(\.dismiss) private var dismiss
    private let formatter = MoneyFormatter()

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
        do {
            let engine = AccountInsightsEngine()
            calculation = .available(
                try engine.distribution(in: snapshot),
                try engine.cashPositions(in: snapshot)
            )
        } catch {
            calculation = .unavailable
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("账户洞察")
                        .font(.title2.weight(.semibold))
                    Text("全部结果在本地按账本事实确定性计算，不设置统一风险线或账户数量阈值。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider()

            switch calculation {
            case let .available(distribution, cashPositions):
                insights(distribution: distribution, cashPositions: cashPositions)
            case .unavailable:
                ContentUnavailableView(
                    "账户洞察暂不可用",
                    systemImage: "chart.pie",
                    description: Text("账本金额无法安全计算；现有账户与资产没有被修改。")
                )
            }
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 600, idealHeight: 680)
    }

    private func insights(
        distribution: AccountDistributionReport,
        cashPositions: [AccountCashPosition]
    ) -> some View {
        VStack(spacing: 0) {
            coverage(distribution)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Picker("分布维度", selection: $dimension) {
                    ForEach(AccountInsightDimension.allCases, id: \.self) {
                        Text($0.rawValue).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 480)

                Table(distributionRows(distribution)) {
                    TableColumn("项目", value: \.title)
                    TableColumn("数量", value: \.countText)
                    TableColumn("已覆盖价值") { row in
                        Text(formatter.string(from: row.valueShare.value))
                            .monospacedDigit()
                    }
                    TableColumn("占已覆盖资产") { row in
                        Text(percentage(row.valueShare.share))
                            .monospacedDigit()
                    }
                }
                .frame(minHeight: 150)

                HStack(spacing: 12) {
                    factCard(
                        "未归属资产",
                        value: "\(distribution.unassignedAssetCount) 项 · \(percentage(distribution.unassignedAssets.share))"
                    )
                    factCard(
                        "无活跃机构账户",
                        value: "\(distribution.accountsWithoutActiveInstitutionCount) 个 · \(percentage(distribution.accountsWithoutActiveInstitution.share))"
                    )
                    factCard(
                        "空账户",
                        value: "\(distribution.emptyAccountIDs.count) 个"
                    )
                }

                Text("现金与用户目标")
                    .font(.headline)
                cashTable(cashPositions)
            }
            .padding(16)
        }
    }

    private func coverage(_ distribution: AccountDistributionReport) -> some View {
        HStack(spacing: 20) {
            LabeledContent(
                "活跃账户",
                value: distribution.activeAccountCount.formatted()
            )
            LabeledContent(
                "活跃机构",
                value: distribution.activeInstitutionCount.formatted()
            )
            LabeledContent(
                "估值覆盖",
                value: "\(distribution.coverage.includedAssetIDs.count)/\(distribution.coverage.activeAssetCount) 项"
            )
            LabeledContent(
                "已覆盖价值",
                value: formatter.string(from: distribution.coverage.coveredValue)
            )
            Spacer()
            if !distribution.coverage.isComplete {
                Label(
                    "缺估值 \(distribution.coverage.missingValuationAssetIDs.count) · 缺汇率 \(distribution.coverage.missingExchangeRateAssetIDs.count)",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.orange)
            }
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func distributionRows(
        _ distribution: AccountDistributionReport
    ) -> [AccountInsightDistributionRow] {
        let accountNames = Dictionary(
            uniqueKeysWithValues: snapshot.accounts.map { ($0.id, $0.name) }
        )
        let institutionNames = Dictionary(
            uniqueKeysWithValues: snapshot.institutions.map { ($0.id, $0.name) }
        )
        switch dimension {
        case .institution:
            return distribution.institutions.map {
                AccountInsightDistributionRow(
                    id: $0.institutionID.uuidString,
                    title: institutionNames[$0.institutionID] ?? "机构不可用",
                    countText: "\($0.activeAccountCount) 个账户",
                    valueShare: $0.valueShare
                )
            }
        case .accountType:
            return distribution.accountTypes.map {
                AccountInsightDistributionRow(
                    id: $0.accountType.rawValue,
                    title: $0.accountType.displayName,
                    countText: "\($0.activeAccountCount) 个账户",
                    valueShare: $0.valueShare
                )
            }
        case .purpose:
            return distribution.purposes.map {
                AccountInsightDistributionRow(
                    id: $0.purpose.rawValue,
                    title: $0.purpose.displayName,
                    countText: "\($0.activeAccountCount) 个账户",
                    valueShare: $0.valueShare
                )
            }
        case .account:
            return distribution.accounts.map {
                AccountInsightDistributionRow(
                    id: $0.accountID.uuidString,
                    title: accountNames[$0.accountID] ?? "账户不可用",
                    countText: "\($0.activeAssetCount) 项资产",
                    valueShare: $0.valueShare
                )
            }
        }
    }

    private func cashTable(_ positions: [AccountCashPosition]) -> some View {
        let rows = cashRows(positions)
        return Group {
            if rows.isEmpty {
                ContentUnavailableView(
                    "没有现金目标事实",
                    systemImage: "banknote",
                    description: Text("添加现金资产或设置目标现金上限后会显示在这里。")
                )
                .frame(minHeight: 120)
            } else {
                Table(rows) {
                    TableColumn("账户", value: \.accountName)
                    TableColumn("现金金额") { row in
                        Text(formatter.string(from: row.cashValue)).monospacedDigit()
                    }
                    TableColumn("现金占已覆盖账户价值") { row in
                        Text(percentage(row.cashShare)).monospacedDigit()
                    }
                    TableColumn("用户目标") { row in
                        Text(row.target.map(formatter.string) ?? "未设置")
                    }
                    TableColumn("事实") { Text($0.status) }
                }
                .frame(minHeight: 150)
            }
        }
    }

    private func cashRows(_ positions: [AccountCashPosition]) -> [AccountCashPositionRow] {
        let accountNames = Dictionary(
            uniqueKeysWithValues: snapshot.accounts.map { ($0.id, $0.name) }
        )
        return positions.compactMap { position in
            let hasEvidence = position.cashValue.amount != .zero
                || position.targetCashCeiling != nil
                || !position.missingValuationCashAssetIDs.isEmpty
                || !position.missingExchangeRateCashAssetIDs.isEmpty
            guard hasEvidence else { return nil }
            let status: String
            switch position.assessment {
            case .notConfigured:
                status = "未设置目标，不判断"
            case .insufficientData:
                status = "资料不足，不判断"
            case .withinTarget:
                status = "未超过用户目标"
            case .aboveTarget(let amount):
                status = "超出用户目标 \(formatter.string(from: amount))"
            }
            return AccountCashPositionRow(
                id: position.accountID,
                accountName: accountNames[position.accountID] ?? "账户不可用",
                cashValue: position.cashValue,
                cashShare: position.cashShareOfCoveredAccountValue,
                target: position.targetCashCeiling,
                status: status
            )
        }.sorted { $0.accountName.localizedStandardCompare($1.accountName) == .orderedAscending }
    }

    private func factCard(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .monospacedDigit()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func percentage(_ share: Decimal?) -> String {
        guard let share else { return "不可用" }
        return NSDecimalNumber(decimal: share).doubleValue.formatted(
            .percent.precision(.fractionLength(1))
        )
    }
}

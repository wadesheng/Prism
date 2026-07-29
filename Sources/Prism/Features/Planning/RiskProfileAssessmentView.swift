import SwiftUI

enum RiskCapacityScenario:
    String,
    CaseIterable,
    Identifiable,
    Sendable
{
    case limited
    case steady
    case strong

    var id: String { rawValue }

    var title: String {
        switch self {
        case .limited:
            "收入或资产缓冲较少，短期亏损会影响必要支出"
        case .steady:
            "有稳定收入和应急储备，可以承受中等波动"
        case .strong:
            "现金流与储备充足，长期亏损也不影响必要支出"
        }
    }

    var score: Int {
        switch self {
        case .limited: 20
        case .steady: 55
        case .strong: 85
        }
    }
}

enum RiskWillingnessScenario:
    String,
    CaseIterable,
    Identifiable,
    Sendable
{
    case preserve
    case rebalance
    case hold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preserve:
            "亏损约 10% 时会优先降低风险"
        case .rebalance:
            "会检查原计划并按目标区间再平衡"
        case .hold:
            "只要长期假设未变，可以继续持有并投入"
        }
    }

    var score: Int {
        switch self {
        case .preserve: 20
        case .rebalance: 55
        case .hold: 85
        }
    }
}

enum InvestmentHorizonScenario:
    Int,
    CaseIterable,
    Identifiable,
    Sendable
{
    case short = 3
    case medium = 10
    case long = 20

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .short: "3 年内可能需要大部分资金"
        case .medium: "约 10 年后开始使用"
        case .long: "20 年以上，以长期积累为主"
        }
    }
}

enum LiquidityNeedScenario:
    String,
    CaseIterable,
    Identifiable,
    Sendable
{
    case high
    case medium
    case low

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high:
            "未来三年可能频繁动用投资资金"
        case .medium:
            "已有应急储备，但仍需保留部分灵活资金"
        case .low:
            "近期支出已有其他资金覆盖"
        }
    }

    var score: Int {
        switch self {
        case .high: 85
        case .medium: 50
        case .low: 15
        }
    }
}

struct ScenarioRiskProfileDraft:
    Equatable,
    Sendable
{
    var capacity: RiskCapacityScenario?
    var willingness:
        RiskWillingnessScenario?
    var horizon:
        InvestmentHorizonScenario?
    var liquidity: LiquidityNeedScenario?
    var maximumDrawdown: Decimal?

    var isComplete: Bool {
        capacity != nil
            && willingness != nil
            && horizon != nil
            && liquidity != nil
            && maximumDrawdown != nil
    }

    func build(
        effectiveAt: Date
    ) throws -> RiskProfileVersion {
        guard let capacity,
              let willingness,
              let horizon,
              let liquidity,
              let maximumDrawdown else {
            throw RiskProfileVersionError
                .invalidRiskCapacityScore
        }
        return try RiskProfileVersion(
            questionnaireVersion:
                "prism-scenario-v2",
            effectiveAt: effectiveAt,
            riskCapacityScore:
                capacity.score,
            riskWillingnessScore:
                willingness.score,
            investmentHorizonYears:
                horizon.rawValue,
            liquidityNeedScore:
                liquidity.score,
            maximumAcceptableDrawdown:
                maximumDrawdown
        )
    }
}

struct RiskProfileAssessmentView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft =
        ScenarioRiskProfileDraft()
    @State private var isSaving = false
    @State private var errorText: String?

    let onSave:
        (RiskProfileVersion) async -> String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(
                    alignment: .leading,
                    spacing: 3
                ) {
                    Text("建立场景化风险画像")
                        .font(
                            .title2.weight(
                                .semibold
                            )
                        )
                    Text(
                        "回答真实资金场景；未完成或取消不会保存任何默认分数。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .disabled(isSaving)
            }
            .padding()
            Divider()
            Form {
                scenarioPicker(
                    "财务承受能力",
                    prompt:
                        "如果投资资产短期下跌，哪种描述最接近你的财务缓冲？",
                    selection: $draft.capacity,
                    values:
                        RiskCapacityScenario
                            .allCases
                ) {
                    $0.title
                }
                scenarioPicker(
                    "风险意愿",
                    prompt:
                        "假设组合在数月内亏损约 10%，你更可能怎么做？",
                    selection:
                        $draft.willingness,
                    values:
                        RiskWillingnessScenario
                            .allCases
                ) {
                    $0.title
                }
                scenarioPicker(
                    "投资期限",
                    prompt:
                        "这笔长期资金预计何时开始大规模使用？",
                    selection: $draft.horizon,
                    values:
                        InvestmentHorizonScenario
                            .allCases
                ) {
                    $0.title
                }
                scenarioPicker(
                    "流动性需求",
                    prompt:
                        "未来三年对随时可用投资资金的依赖程度如何？",
                    selection:
                        $draft.liquidity,
                    values:
                        LiquidityNeedScenario
                            .allCases
                ) {
                    $0.title
                }
                Section("最大可接受回撤") {
                    Picker(
                        "在不改变长期计划的前提下，最多能接受多大阶段性亏损？",
                        selection:
                            $draft
                                .maximumDrawdown
                    ) {
                        Text("请选择")
                            .tag(
                                Optional<
                                    Decimal
                                >.none
                            )
                        ForEach(
                            [5, 10, 15, 20, 30, 40],
                            id: \.self
                        ) { percent in
                            Text("\(percent)%")
                                .tag(
                                    Optional(
                                        Decimal(
                                            percent
                                        ) / 100
                                    )
                                )
                        }
                    }
                }
                if let errorText {
                    Text(errorText)
                        .foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text(
                    "完成后生成带版本和生效时间的画像；不会自动产生交易指令。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("保存风险画像") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(
                    !draft.isComplete
                        || isSaving
                )
            }
            .padding()
        }
        .frame(
            minWidth: 680,
            idealWidth: 760,
            minHeight: 620,
            idealHeight: 700
        )
        .interactiveDismissDisabled(isSaving)
    }

    private func scenarioPicker<Value>(
        _ title: String,
        prompt: String,
        selection: Binding<Value?>,
        values: [Value],
        label: @escaping (Value) -> String
    ) -> some View
    where Value: Hashable {
        Section(title) {
            Text(prompt)
                .font(.callout)
            Picker(
                title,
                selection: selection
            ) {
                Text("请选择")
                    .tag(Optional<Value>.none)
                ForEach(
                    values,
                    id: \.self
                ) { value in
                    Text(label(value))
                        .tag(Optional(value))
                }
            }
            .labelsHidden()
        }
    }

    private func save() {
        do {
            let profile = try draft.build(
                effectiveAt: Date()
            )
            isSaving = true
            Task { @MainActor in
                let error = await onSave(profile)
                isSaving = false
                if let error {
                    errorText = error
                } else {
                    dismiss()
                }
            }
        } catch {
            errorText =
                "请完成全部五个场景问题。"
        }
    }
}

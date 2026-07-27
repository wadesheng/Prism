import Foundation

extension Asset: Identifiable {}
extension Liability: Identifiable {}

extension ValuationMethod {
    var displayName: String {
        switch self {
        case .marketPrice: "市场价格"
        case .manual: "手工录入"
        case .appraisal: "评估值"
        }
    }
}

extension AssetCategory {
    var displayName: String {
        switch self {
        case .cash: "现金"
        case .deposit: "存款"
        case .stock: "股票"
        case .fund: "基金"
        case .wealthManagement: "理财"
        case .bond: "债券"
        case .realEstate: "不动产"
        case .insuranceCashValue: "保险现金价值"
        case .pension: "养老金"
        case .other: "其他"
        }
    }

    var actionPlanDisplayName: String {
        switch self {
        case .cash: "现金"
        case .deposit: "存款"
        case .stock: "股票"
        case .fund: "基金"
        case .wealthManagement: "理财"
        case .bond: "债券"
        case .realEstate: "房产"
        case .insuranceCashValue: "保险现金价值"
        case .pension: "养老金"
        case .other: "其他资产"
        }
    }
}

extension GoalKind {
    var displayName: String {
        switch self {
        case .emergencyFund: "应急金"
        case .housing: "住房"
        case .education: "教育"
        case .retirement: "养老"
        case .majorPurchase: "大额消费"
        case .custom: "自定义"
        }
    }
}

extension Market {
    var displayName: String {
        switch self {
        case .mainlandChina: "中国大陆"
        case .hongKong: "中国香港"
        case .unitedStates: "美国"
        case .notApplicable: "不适用"
        }
    }
}

extension LiquidityLevel {
    var displayName: String {
        switch self {
        case .high: "高"
        case .medium: "中"
        case .low: "低"
        case .illiquid: "非流动"
        }
    }
}

extension LiabilityKind {
    var displayName: String {
        switch self {
        case .creditCard: "信用卡"
        case .consumerLoan: "消费贷"
        case .mortgage: "房贷"
        case .other: "其他"
        }
    }
}

extension AccountType {
    var displayName: String {
        switch self {
        case .bank: "银行账户"
        case .securities: "证券账户"
        case .cash: "现金账户"
        case .electronicWallet: "电子钱包"
        case .retirement: "退休账户"
        case .other: "其他账户"
        }
    }
}

extension AccountPurpose {
    var displayName: String {
        switch self {
        case .dailySpending: "日常支出"
        case .emergencyReserve: "应急储备"
        case .savingsGoal: "储蓄目标"
        case .investment: "投资"
        case .retirement: "退休"
        case .other: "其他"
        }
    }
}

extension AccountAccessibility {
    var displayName: String {
        switch self {
        case .immediatelyAvailable: "随时可用"
        case .conditional: "有条件可用"
        case .restricted: "受限"
        case .longTermLocked: "长期锁定"
        }
    }
}

extension ReviewCadence {
    var displayName: String {
        switch self {
        case .monthly: "每月"
        case .quarterly: "每季度"
        case .annual: "每年"
        case .onDemand: "按需"
        }
    }
}

extension ReconciliationStatus {
    var displayName: String {
        switch self {
        case .draft: "草稿"
        case .partial: "部分对账"
        case .reconciled: "已对账"
        case .undone: "已撤销"
        case .superseded: "已取代"
        }
    }
}

extension DataQualitySeverity {
    var displayName: String {
        switch self {
        case .critical: "需要处理"
        case .warning: "建议关注"
        case .info: "提示"
        }
    }
}

extension DataQualityEntityType {
    var displayName: String {
        switch self {
        case .asset: "资产"
        case .liability: "负债"
        case .valuation: "估值"
        case .portfolio: "资产组合"
        }
    }
}

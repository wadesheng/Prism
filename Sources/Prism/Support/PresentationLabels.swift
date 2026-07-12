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

extension AppStoreError {
    var userFacingDescription: String {
        switch self {
        case .busy:
            "账本正在执行另一项操作，请稍后再试。"
        case .repository:
            "本地账本操作失败，现有数据未被更改。"
        case .assetCurrencyChangeRequiresMigration:
            "已有历史估值的资产不能直接更改币种，请使用后续迁移流程。"
        case .valuationAssetMismatch:
            "估值与资产或币种不匹配，请检查输入。"
        default:
            "账本数据无法安全处理。"
        }
    }
}

extension AppStoreError {
    var userFacingDescription: String {
        switch self {
        case .busy:
            "账本正在执行另一项操作，请稍后再试。"
        case .repository:
            "本地账本操作失败，现有数据未被更改。"
        case .assetCurrencyChangeRequiresMigration:
            "已有历史估值的资产不能直接更改币种，请使用后续迁移流程。"
        case .duplicateInstitution:
            "同一机构不能重复添加。"
        case .duplicateInstitutionName:
            "已有同名的活跃机构，请使用其他名称。"
        case .missingInstitution:
            "找不到要更新的机构，请刷新后重试。"
        case .inactiveInstitution:
            "已归档机构不能用于新建或改绑账户。"
        case .institutionLifecycleRequiresDedicatedAction:
            "请使用专用归档操作更改机构状态。"
        case .archivedInstitutionImmutable:
            "已归档机构保留历史身份，不能再编辑。"
        case .institutionHasAccountHistory:
            "该机构已有账户引用，只能归档，不能永久删除。"
        case .duplicateAccount:
            "同一账户不能重复添加。"
        case .duplicateAccountName:
            "已有同名的活跃账户，请使用其他名称。"
        case .missingAccount:
            "找不到要更新的账户，请刷新后重试。"
        case .inactiveAccount:
            "已归档账户不能承接新资产或新转账。"
        case .accountLifecycleRequiresDedicatedAction:
            "请使用专用归档操作更改账户状态。"
        case .archivedAccountImmutable:
            "已归档账户保留历史身份，不能再编辑。"
        case .accountHasAssetHistory:
            "该账户已有资产历史，只能归档，不能永久删除。"
        case .accountHasTransferHistory:
            "该账户已有转账历史，只能归档，不能永久删除。"
        case .accountHasActiveAssets(_, let count):
            "该账户仍有 \(count) 项活跃资产，请先将这些资产移出或归档。"
        case .institutionLimitReached:
            "个人版最多保存 100 个机构，请先整理现有机构。"
        case .accountLimitReached:
            "个人版最多保存 500 个账户，请先整理现有账户。"
        case .duplicateTransfer:
            "同一转账记录不能重复保存。"
        case .missingTransfer:
            "找不到这条转账记录，请刷新后重试。"
        case .voidedTransfer:
            "这条转账已经作废，不能再次更改。"
        case .futureTransferDate:
            "转账只能记录北京时间今天或更早的已发生事实。"
        case .transferLimitReached:
            "个人版最多保存 10,000 条转账；作废记录也会保留并计入上限。"
        case .valuationAssetMismatch:
            "估值与资产或币种不匹配，请检查输入。"
        case .valuationDateConflict:
            "该日期已有另一条估值记录，请选择其他日期。"
        case .duplicateImportFile:
            "这份文件已导入且仍然生效，无需重复导入。"
        case .duplicateImportBatch, .invalidImportProposal:
            "导入批次与现有账本冲突，未写入任何数据。"
        case .missingImportBatch:
            "找不到这条导入记录，账本未被更改。"
        case .importBatchAlreadyReverted:
            "这批导入已经撤销。"
        case .importBatchChanged:
            "导入后的资产或估值已被修改，不能整批撤销。"
        case .importBatchHasDependencies:
            "导入资产已有后续估值、交易或历史状态，不能整批撤销。"
        case .invalidPeriodicReport:
            "当前账本证据无法生成有效周期报告，未写入任何数据。"
        case .staleActionPlanProposal:
            "账本已发生变化，请重新生成并确认行动计划。"
        case .missingActionPlan, .missingActionPlanTask:
            "找不到对应的行动计划或任务，账本未被更改。"
        case .invalidActionPlan:
            "当前证据无法安全保存行动计划，账本未被更改。"
        default:
            "账本数据无法安全处理。"
        }
    }
}

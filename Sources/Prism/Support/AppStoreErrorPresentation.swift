extension AppStoreError {
    var userFacingDescription: String {
        switch self {
        case .busy:
            "账本正在执行另一项操作，请稍后再试。"
        case .repository(
            .staleRevision
        ):
            "账本已在其他窗口更新，本次操作未保存。请重新载入最新数据后重试。"
        case .repository:
            "本地账本操作失败，现有数据未被更改。"
        case .assetCurrencyChangeRequiresMigration:
            "已有历史估值的资产不能直接更改币种，请使用后续迁移流程。"
        case .stockAssociationRequired:
            "股票资产必须先关联经过验证的公司股票。"
        case .invalidStockQuantity:
            "股票持仓数量必须是大于零的整数。"
        case .duplicateActiveStockPosition:
            "同一账户已经有这只股票的活跃持仓。"
        case .stockAssociationImmutable:
            "已保存的股票不能更换上市证券关联。"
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
        case .inactiveLiability:
            "已归档负债不能追加余额记录。"
        case .liabilityObservationCurrencyMismatch:
            "余额币种必须与负债原币种一致。"
        case .liabilityObservationDateConflict:
            "该对账日已经有一条余额事实，不能静默覆盖。"
        case .futureLiabilityObservationDate:
            "负债对账日不能晚于 UTC 今天。"
        case .staleLiabilityReconciliationPreview:
            "账本在预览后已经变化，请重新生成负债差异预览。"
        case .duplicateLiabilityReconciliationRecord:
            "这次负债对账已经确认，不能重复写入。"
        case .valuationAssetMismatch:
            "估值与资产或币种不匹配，请检查输入。"
        case .valuationDateConflict:
            "该日期已有另一条估值记录，请选择其他日期。"
        case .invalidReconciliation:
            "对账候选与当前账本不一致，没有写入任何数据。"
        case .ambiguousCashAssets:
            "该账户存在多个同币种现金 Asset，暂时无法确定目标；请先整理资产。"
        case .cashAssetNameRequired:
            "请输入新增现金 Asset 的名称，再重新生成预览。"
        case .unsupportedCashReconciliationAccountType:
            "该账户类型不支持现金余额对账。"
        case .futureReconciliationDate:
            "对账日不能晚于 UTC 今天。"
        case .staleReconciliationPreview:
            "账本在预览后已经变化，请重新生成差异预览。"
        case .duplicateReconciliationRecord:
            "这次对账已经确认，不能重复写入。"
        case .missingReconciliationMappingTemplate:
            "找不到这份 CSV 映射模板，请刷新后重试。"
        case .reconciliationMappingTemplateInUse:
            "这份映射模板已有对账记录引用，不能删除；可以新增版本或改名。"
        case .missingReconciliationMappingTemplateVersion:
            "所选映射模板版本已不存在，请重新选择并生成预览。"
        case .duplicateReconciliationSnapshot:
            "相同账户、日期、币种和余额的快照已经确认，默认不重复写入。"
        case .staleSecuritiesReconciliationPreview:
            "账本在证券持仓预览后已经变化，请重新生成匹配预览。"
        case .invalidSecuritiesReconciliationAccount:
            "证券持仓对账只能写入预先选定的活跃证券账户。"
        case .duplicateSecuritiesReconciliationRecord,
             .duplicateSecuritiesReconciliationFile:
            "这份证券持仓快照已经确认，不能重复写入。"
        case .invalidSecuritiesReconciliationProposal:
            "证券持仓决策与当前账本冲突，整批没有写入任何数据。"
        case .staleReconciliationDraft:
            "账本在草稿形成后已经变化，请重新生成对账预览。"
        case .invalidReconciliationDraft:
            "对账草稿的目标、时间或保留字段无效，没有写入财务事实。"
        case .missingReconciliationWorkflowRecord:
            "找不到对应的对账记录，请刷新后重试。"
        case .invalidReconciliationCorrection:
            "更正记录必须指向同一目标下仍生效的对账，未写入任何数据。"
        case .reconciliationUndoHasDependencies:
            "该对账已有后续对账、报告、计划或财务事实引用，不能整批撤销；请创建更正对账。"
        case .reconciliationUndoFactsChanged:
            "对账写入的事实后来已被修改，旧批次不能覆盖这些更新；请创建更正对账。"
        case .missingMonthEndBaseline:
            "找不到可更正的月末基线，或该版本已经被取代。"
        case .missingExpectedCashEvent:
            "找不到要修改的现金事项，请刷新后重试。"
        case .expectedCashEventNotFuture:
            "现金事项及其被编辑版本必须发生在分析日之后。"
        case .expectedCashEventTooFar:
            "现金事项首次发生日期最多可安排在未来五年内。"
        case .invalidExpectedCashEvent:
            "现金事项的名称、金额区间、币种或版本无效，账本未被更改。"
        case .missingExpectedCashOccurrence:
            "找不到要处理的现金事项实例，请刷新后重试。"
        case .invalidExpectedCashOccurrence:
            "事项实例的周期、状态或改期关系无效，账本未被更改。"
        case .invalidCashSafetyForecast:
            "当前证据无法形成有效的 90 天现金安全预测，账本未被更改。"
        case .missingLongTermScenario:
            "找不到所选长期情景版本，请刷新后重试。"
        case .invalidLongTermWealth:
            "长期情景的基线、假设、版本或投影结果无效，账本未被更改。"
        case .noAccountsDueForFinancialReview:
            "所选期间没有到期的账户、资产或负债。请调整期间，或先设置复核频率。"
        case .missingFinancialReviewSession:
            "找不到这次财务复核会话，请刷新后重新开始。"
        case .invalidFinancialReviewSession:
            "财务复核的期间、范围或状态无效，账本未被更改。"
        case let .staleFinancialReview(
            expected,
            actual
        ):
            "这次已完成的财务复核基于账本版本 \(expected)，当前已是版本 \(actual)。请基于当前账本开始同一期间的新复核并完成后，再冻结或更正基线。"
        case .financialReviewNotComplete:
            "本期财务复核还有对象缺少证据，全部完成后才能冻结月末基线。"
        case .financialReviewPeriodMismatch:
            "复核会话的结束日期与所选月末不一致，请选择对应月份。"
        case let .financialReviewReportingCurrencyMismatch(
            expected,
            _
        ):
            "月末基线必须使用当前账本报告币种 \(expected.isoCode)。如需变更，请先在设置中更改报告币种，再重新完成本期复核。"
        case let .financialReviewConfirmationBlocked(
            _,
            _,
            blocker
        ):
            switch blocker {
            case .missingValuation:
                "截至本期末仍缺少估值。请先录入本期末或更早日期的估值；“事实无变化”不能代替缺失的金额。"
            case .missingLiabilityObservation:
                "截至本期末仍缺少负债余额。请先录入本期末或更早日期的余额；“事实无变化”不能代替缺失的金额。"
            case .missingExchangeRate:
                "当前事实缺少换算为账本报告币种所需的汇率。请先补齐本期末或更早日期的汇率，再确认无变化。"
            }
        case .financialReviewSubjectInOpenSession:
            "该对象仍在未完成的财务复核范围中。请先完成本期事实确认，再归档。"
        case .monthEndBaselineCoverageIncomplete:
            "复核虽已完成，但仍有估值或汇率覆盖缺口；补齐后才能冻结完整月末基线。"
        case .invalidManualExchangeRate:
            "参考汇率无效或日期晚于今天，账本未被更改。请检查币种、正数汇率、日期和来源。"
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
        case .invalidReviewCadenceSubject:
            "只能为活跃账户、活跃负债或未归属的活跃资产设置复核频率。"
        default:
            "账本数据无法安全处理。"
        }
    }
}

# Prism 测试与发布门禁

## 标准命令

```bash
swift test
swift build -c release
./script/run_performance_gates.sh
./script/build_and_run.sh --verify
git diff --check
```

`swift test` 覆盖金额与汇率、加密 SQLite 账本、CAS 并发写入、旧账本迁移、PBKDF2 + ChaChaPoly 加密备份/恢复、财务健康、持仓盈亏、收益率、风险、目标投影、再平衡、压力测试、版本化报告、行动计划/复盘和展示模型。

## 本地财务顾问契约门禁

本批只完成安全输入、报告领域与隐私投影，不调用 Ollama 或任何其他模型，不把顾问报告归档到加密账本，也不暴露顾问 UI、自动生成或手动生成入口。现有日报 Ollama Provider 不等同于完整财务顾问 Provider。后续 Provider 必须只把这里生成的规范输入交给本机回环 Ollama；后续归档和 UI 必须继续消费验证后的报告，不能绕过本节边界。

| 类别 | 要求 |
| --- | --- |
| Privacy projection | `AdvisorInputBuilder` 只能投影稳定聚合事实。完整夹具的固定白名单为 66 个 metric ID，其中 25 个是 `stress.baseline`、`stress.stressed` 与 `stress.impact` 指标；缺失可选证据时保持缺失并记录 data gap，不伪造指标、提案或资讯引用 |
| Forbidden fields | 规范 JSON 的负面测试必须排除资产、负债和目标名称，证券标识，估值来源/备注，汇率来源，资产/负债/目标/估值/配置策略/交易 UUID，交易原始金额及领域归一化后的金额，以及 `portfolioInput`、`canonicalInput`、`entityID`、`instrumentIdentifier`、`orderedTransactions`、`allocationPolicyID`、`snapshot`、`portfolioAnalysis` 等内部结构名 |
| Trust boundary | 根 `AdvisorAnalysisInput` 只有受信 `AdvisorInputBuilder` 持有内部构造授权，类型仅 `Encodable` 且不实现 `Decodable`，外部 JSON 因而不能构造或恢复受信根。Provider JSON 只能先严格解码为 `AdvisorReportCandidate`；候选的结构有效性不授予引用权限。只有以创建候选时的精确受信输入建立证据目录，并校验 revision、formula、input digest、metric/news/proposal 引用、置信度和本机 Ollama audit 后，才能得到验证后的 `AdvisorReport`。从持久化解码时也必须重新对相同受信输入授权，候选或自洽伪造目录不能成为信任根 |
| Canonical integrity | Builder 输出、嵌套事实、集合和目录顺序均规范化；嵌套非规范字符串、重复、越界集合、候选未知字段与派生字段篡改 fail closed。当前独立 golden digest 固定为输入 `fe44d6cfcd93ca5e0d32e0eaeb7b009e4ff95e248b56498c286a39545c17c786`、证据目录 `56a6627ca2ca1ac74e923a182fee3172f69448426f8a0c10de34b6969788e6e4` |
| Confidence | `maximumAllowedConfidence = min(completeness, freshness, consistency)`。完整/部分/降级完整性上限为 0.8/0.6/0.35；关键缺估值或汇率、过期估值、正常新鲜度上限为 0.35/0.5/0.8；无缺口、计算不可用或缺压力测试、其他缺口的一致性上限为 0.8/0.5/0.6。验证后的报告置信度不得超过该上限 |

可复现专项命令：

```bash
swift test --filter AdvisorAnalysisInputTests
swift test --filter AdvisorReportDomainTests
swift test --filter AdvisorInputBuilderTests
```

2026-07-12 代码提交 `34a5512` 对应代码树的新鲜证据：三条命令分别为 8 项/1 套件、15 项/1 套件、7 项/1 套件，合计 30 项测试、零失败；Debug 全量为 798 项测试、90 个套件、零失败。此后的提交只修改本文档与发布证据，不改变受测代码。`AdvisorAnalysisInput` 改为只有 Builder 可构造且不可解码后，此前 5 个根 decode 测试对应的入口已从生产 API 删除；当前 8 项根输入测试改为验证 Builder-only 构造、无 `Decodable` conformance、规范编码与摘要、边界及嵌套 wire 约束，不能把已删除的 5 项继续加进当前数量。报告候选的严格 decode 与受信再授权仍由 15 项报告领域测试覆盖。

当前代码树（生产代码最近变更为 `34a5512`，此后仅有文档提交）已新鲜运行 `swift test -c release`：798 项测试、90 个套件、零失败；`./script/run_performance_gates.sh` 的五个独立 Release 进程也全部通过，当前实测见下方性能表。Builder-only 改动前顾问契约树的 Release 803 项/90 套件与旧性能数值仍只保留为历史证据。此前性能脚本首次在受限沙箱内因 SwiftPM 无法写入 `~/.cache/clang/ModuleCache` 而在首个基准编译前退出；本次证据来自允许用户缓存写入环境中的完整成功重跑，该环境权限失败不是产品或性能失败。

本批没有更新截图证据。用户已同意个人 Beta 先按日志和自动化验证、后续发现 UI 问题再反馈；浅色/深色/提高对比度截图以及完整键盘交互仍是开放的商业发布门禁。Provider、加密归档和顾问 UI 也仍为开放实现门禁，不能由本节契约测试代替。

## 工作区工具栏搜索门禁

| 类别 | 要求 |
| --- | --- |
| Scope | 工具栏搜索只在资产、情报、计划和报告工作区出现；覆盖资产、经审核的官方资讯、周期报告、财务目标与行动计划 |
| Existing workspaces | 资产按名称或类别搜索；官方资讯按事件标题、来源或关联原因搜索 |
| Shared matching | 周期报告、财务目标和行动计划使用同一匹配器：空白查询显示全部、查询去除首尾空白、中文按字段内子串匹配、拉丁文本忽略大小写，且不跨字段拼接命中 |
| Reports | 报告类型、期间、状态、报告币种和生成修订可搜索；筛选隐藏当前报告或生成新报告后，选择必须回落到仍可见的报告 |
| Plans | 财务目标按标题、类型、状态和解释搜索；行动计划按摘要、状态和本地化类别搜索；筛选隐藏当前计划后，选择必须回落到仍可见的计划 |

专项命令：

```bash
swift test --filter WorkspaceSearch
swift test --filter AppSection
swift test --filter PeriodicReportSearch
swift test --filter PlanWorkspaceSearch
```

2026-07-12 搜索功能批次当时树的历史证据：以上四个可复现专项命令均为零失败；当时全量 `swift test` 为 749 项测试、87 个套件、零失败。该数值不代表当前顾问契约树；当前树全量结果见上方顾问契约门禁。用户选择继续暂缓截图，因此本证据不声称已完成视觉验收，也不据此放行商业发布。

## 资产估值历史门禁

| 类别 | 要求 |
| --- | --- |
| Scope | 只显示当前选择资产的完整估值历史，不混入其他资产记录 |
| Ordering | 按估值日期倒序展示；日期相同时使用稳定标识确定顺序 |
| Evidence | 每条记录保留日期、金额、估值方式和来源，所有估值方式使用稳定的用户可见标签 |
| Read-only | 历史界面只供查看，不提供新增、编辑或删除入口 |

专项命令：

```bash
swift test --filter AssetValuationHistoryPresentationTests
```

2026-07-12 资产估值历史批次当时树的历史证据：专项命令为 3 项测试、1 个套件、零失败；当时全量 `swift test` 为 737 项测试、84 个套件、零失败。该数值不代表当前顾问契约树；当前树全量结果见上方顾问契约门禁。用户选择暂缓截图验证，因此不声称已完成视觉验收，商业发布视觉门仍开放。

## 崩溃面与并发安全门禁

2026-07-12 当前代码树在 M4 / 48 GB、arm64 macOS 上完成两次全量动态检查：

```bash
swift test --sanitize=address
swift test --sanitize=thread
```

当前代码树的 Address Sanitizer 与 Thread Sanitizer 均为 798 项测试、90 个套件、零失败，命令退出码均为 0，运行期间没有 sanitizer 报告。覆盖范围包含加密 SQLite、跨实例 CAS、开发密钥创建锁、诊断密钥轮换与初始化交错、市场/情报控制器调度、四类独立加密存储、提醒、备份恢复、周期报告、行动计划、本地诊断及顾问契约。此前官方资讯边界当时树的 734 项/83 套件结果仅保留为历史证据。

Sanitizer 结果只证明测试已执行路径没有触发其可检测的问题，不代表不存在逻辑错误，也不能替代长时间运行、低磁盘空间、系统休眠唤醒、真实 Keychain、UI 或签名包验收。新增并发、C API/unsafe 内存或持久化边界后必须重新运行对应 sanitizer。

## 双层本地诊断门禁

| 类别 | 要求 |
| --- | --- |
| Current Mac only | `diagnostics.enc` 位于构建隔离的 Application Support 根目录；独立密钥为 `WhenUnlockedThisDeviceOnly` 且不可同步 |
| Data minimization | 只接受固定事件、结果、失败分类、时间和版本；不接受金额、持仓、标的、账户、路径、自由文本或原始错误 |
| Confidentiality/integrity | ChaChaPoly、认证版本头、256 KiB 上限、owner-only 权限、跨实例 CAS 与原子替换；错误密钥、篡改和截断 fail closed |
| Retention/UI | 最近 100 条；设置页只读，无复制、分享或导出；清除后删除文件并轮换独立密钥 |
| Non-authoritative | 诊断失败不得回滚、重试或改变财务操作；界面明确显示记录不完整 |
| Isolation | `.prismbackup`、完整 JSON/CSV 和单份报告 Markdown 不含诊断；完整删除覆盖诊断文件与第五个精确 Keychain 服务 |

2026-07-12 当前代码树的新鲜证据：Debug、Release、ASan 与 TSan 均为 798 项测试、90 个套件、零失败，两个 sanitizer 命令退出码均为 0 且无报告；官方五进程 Release 性能门禁通过。`./script/package_release.sh --local` 完成 Release 构建和本地包验证；`dist/release/Prism.app` 的可执行文件经 `file` 验证为 Mach-O arm64，`lipo -archs` 只返回 `arm64`，`codesign --verify --deep --strict` 退出 0。此前官方资讯边界当时树的 734 项/83 套件及其真实进程与固定日志事件验收，以及 Builder-only 改动前顾问契约树的 803 项/90 套件，均只保留为历史证据；本次没有重新声称真实进程/日志或截图验收。桌面控制桥读取 Prism 窗口时关闭；用户同意个人 Beta 迭代先采用日志验收并在发现 UI 问题后反馈，因此视觉门禁仍未完成且不得据此放行商业发布。完整顾问 Provider、加密归档和顾问 UI 也仍未实现。

专项命令：

```bash
swift test --filter 'LocalDiagnosticRecordTests|LocalDiagnosticsKeyProviderTests|EncryptedLocalDiagnosticsRepositoryTests'
swift test --filter 'LocalDiagnosticsControllerTests|LocalDiagnosticsPresentationTests|LocalDiagnosticsIntegrationTests'
```

## CSV 资产快照导入门禁

| 类别 | 要求 |
| --- | --- |
| File boundary | 只接受最大 25 MiB 的普通非符号链接文件；支持 UTF-8 与带 BOM 的 UTF-16 LE/BE，拒绝无效字节和 NUL |
| Mapping | 7 个必填目标字段均需映射，来源列不可复用；映射随批次进入加密账本与备份 |
| Validation | 错误行不阻塞有效行；确定重复不可进入提案，可能重复默认不选；单批最多 10,000 项 |
| Atomicity | 应用与撤销各自只允许一个 CAS revision/save；失败、重复和依赖冲突保持账本不变 |
| Privacy | 不保存原始 CSV 或完整路径；只保存文件名、SHA-256、时间、映射和撤销所需的已导入对象 |

专项命令：

```bash
swift test --filter 'CSVImportTests|ImportBatchTests|AssetImportStoreTests|AssetImportWorkflowTests'
./script/run_performance_gates.sh
```

## 首次启动门禁

| 类别 | 要求 |
| --- | --- |
| Eligibility | 全新 revision 0 空账本显示引导；已有非空账本严格迁移完成状态且不被打断 |
| Privacy ordering | 外部行情和资讯运行时只能在引导完成后准备；引导明确本地账本、有限网络与无云端 AI 回退 |
| Atomic ledger setup | 报告币种与五维风险画像在一个 CAS revision/save 中提交；保存失败不得标记引导完成 |
| Risk identity | 承受能力、意愿、期限、流动性需求和最大回撤全部进入带问卷版本及生效时间的 `RiskProfileVersion` |
| Local AI | 可跳过；启用时只接受 localhost/127.0.0.1/::1 的 HTTP Ollama 地址 |

专项命令：

```bash
swift test --filter 'SettingsTests|AppStoreTests.onboardingConfigurationIsAtomic|AppBootstrapTests'
```

## 加密账本备份门禁

| 类别 | 要求 |
| --- | --- |
| Format | `PRISM-BACKUP` envelope、payload 和 KDF 均版本化；未知版本、弱/过强迭代次数及异常 salt fail closed |
| Confidentiality | PBKDF2-HMAC-SHA256 600,000 次派生独立 256-bit key；ChaChaPoly 密文不得包含资产、负债、金额、分析字段或口令 |
| Integrity | header 作为 associated data；口令错误、header/ciphertext/tag 任一篡改均不能得到 payload |
| Import boundary | 只接受普通非符号链接文件，读取上限 64 MiB；解密后先展示摘要，显式确认前不可得到可恢复 snapshot |
| Atomic restore | 导入 revision/timestamp 不成为本地 CAS 身份；恢复只生成 `current + 1`，保存失败、并发和溢出保持当前账本不变 |
| Scope | 包含账本、汇率、分析输入、导入审计、周期报告历史和行动计划历史；不包含缓存、Provider API Key、资讯或应用偏好 |
| Valuation evidence | appraisal 方式、来源和备注必须经 seal/open/restore 精确保留；加密备份本体不得出现备注明文 |

专项命令：

```bash
swift test --filter PrismBackupServiceTests
swift test --filter BackupRestorePreviewTests
swift test --filter BackupWorkflowTests
swift test --filter 'AppStoreTests.restore|AppStoreTests.concurrentRestore'
```

## 可读账本导出门禁

| 类别 | 要求 |
| --- | --- |
| Complete JSON | 版本化 envelope、排序键、毫秒级 ISO 8601 时间；解码后必须与完整 `LedgerSnapshot` 相等 |
| Complete CSV | 资产、全部估值和负债为表格行；`completeSnapshot.detailsJSON` 必须精确还原完整账本 |
| Valuation evidence | JSON 解码及 CSV `completeSnapshot.detailsJSON` 解码后，估值方式、来源和备注必须精确保留 |
| Spreadsheet safety | RFC 4180、UTF-8、CRLF；`= + - @` 及前导空白变体不得成为电子表格公式 |
| Privacy | 只接受 `LedgerSnapshot` 输入；不得包含缓存、API Key、偏好或完整本地路径 |
| Product truth | 明确标示 JSON/CSV 为未加密明文，且不可替代 `.prismbackup` 恢复文件 |

专项命令：

```bash
swift test --filter ReadableLedgerExportTests
```

## 估值证据专项门禁

| 类别 | 要求 |
| --- | --- |
| Editable evidence | 资产编辑器允许选择估值方式、填写非空来源及最多 4,096 UTF-8 字节的可选备注 |
| Read-only history | 资产估值历史按既有稳定顺序展示方式、来源和备注，不提供历史修改入口 |
| Persistence | 加密账本重开、`.prismbackup` seal/open/restore、完整 JSON 和 CSV `completeSnapshot.detailsJSON` 均精确保留方式、来源和备注 |
| Confidentiality truth | 加密账本与 `.prismbackup` 不得出现备注明文；普通 JSON/CSV 按产品定义是未加密明文，不适用该断言 |
| Visual gate | 本轮截图验收暂缓；未完成视觉验收不得据此放行商业发布 |

专项命令：

```bash
swift test --filter 'PortfolioTests|EncryptedSQLiteLedgerRepositoryTests'
swift test --filter 'AssetEditorDraftTests|AssetValuationHistoryPresentationTests'
swift test --filter 'PrismBackupServiceTests|ReadableLedgerExportTests'
```

2026-07-12 估值证据批次当时树的历史证据：备份与可读导出联合专项为 10 项测试、2 个套件、零失败；当时全量 `swift test` 为 762 项测试、87 个套件、零失败。该数值不代表当前顾问契约树；当前树全量结果见上方顾问契约门禁。截图验收仍暂缓，因此本证据不声称视觉验收完成，也不据此放行商业发布。

## 周期报告中心门禁

| 类别 | 要求 |
| --- | --- |
| Periods | 月报、季报和年度回顾使用本地日历的精确起止日期与稳定类型标识 |
| Evidence | 只归档净资产、现金流、应急金、目标、类别配置、数据质量与风险画像等有界事实；最多 120 份 |
| Truthfulness | 第一份同类报告明确缺少基线；只比较已有同类归档事实；无执行记录时不做市场、现金流或操作归因 |
| Persistence | 生成只增加一个 CAS 修订；相同期间和相同事实不重复写入；历史随加密备份、完整 JSON/CSV 和恢复保留 |
| Tamper resistance | 未知公式版本、伪造派生状态、跨类型比较基线和超限集合解码失败 |
| Export privacy | 单份 Markdown 只含报告证据、公式/修订和缺口，不含缓存、密钥或完整路径，并明确标示未加密 |

专项命令：

```bash
swift test --filter PeriodicReportTests
swift test --filter 'PeriodicReportTests|PrismBackupServiceTests|ReadableLedgerExportTests'
```

## 行动计划与复盘门禁

| 类别 | 要求 |
| --- | --- |
| Proposal | 只接受确定性再平衡中的越界类别；15/10/5 个百分点优先级边界、排序和 SHA-256 提案指纹可复现 |
| Confirmation | 用户明确确认后才保存；实时重建提案并比较指纹；过期提案、重复指纹和失败保存不产生额外修订 |
| Manual state | 任务状态仅由用户手动选择；状态时间单调且计划最多包含一个类别一项任务 |
| Review truth | 只比较创建时与当前类别事实；无执行证据时必须显示不能归因，不得声称计划收益或交易完成 |
| Bounds | 最多 100 个计划、每个最多 24 次复盘；只淘汰最早归档计划，全为活跃计划时拒绝静默删除 |
| Compatibility | 报告币种或配置策略变化时保留原计划并要求重新确认；归档或已结束计划不再提醒 |
| Persistence | 确认、状态、复盘和归档各一个 CAS 保存；加密备份、恢复及完整 JSON/CSV 保留历史；旧账本缺字段迁移为空历史 |
| UI/privacy | 原生分栏保留稳定选择、状态同时使用文字与语义色；系统通知只包含数量，不含计划标题、类别或金额；VoiceOver 不属于验收范围 |

专项命令：

```bash
swift test --filter 'ActionPlanDomainTests|ActionPlanProposalTests|ActionPlanStoreTests|ActionPlanPresentationTests'
swift test --filter 'FinancialReminderEngineTests|ReminderNotificationTests|PrismBackupServiceTests|ReadableLedgerExportTests'
```

## Phase C 市场数据基础门禁

| 类别 | 要求 |
| --- | --- |
| Provider contract | 成功、超时、HTTP 401/403/429/5xx、畸形响应、取消、批次和响应体上限均返回稳定类型结果 |
| Identity/provenance | MIC 命名空间、币种、市场时间、获取时间、延迟、来源 URL、许可 ID 和用途不可被 Codable 绕过 |
| License | 未配置、个人用途、市场未获准、撤销及精确到期边界全部 fail closed；stale fallback 不得绕过许可 |
| Cache | 行情缓存与财务账本分离加密；损坏、错误密钥、大小上限、CAS 失败和原子替换均不破坏账本 |
| Atomic application | Provider 只接收值快照；revision、标的、数量、币种、TTL 或许可不匹配时整批拒绝，仓库失败完整回滚 |
| Lifecycle | 启动、Cmd-R、手动刷新、场景停用、服务切换和并发授权变更不得产生晚到写入或旧配置覆盖 |
| Product truth | 行情不可用、过期或未授权时，所有估值驱动入口必须说明使用本地历史记录而非当前可交易价格 |

专项命令：

```bash
swift test --filter Market
swift test --filter TwelveDataQuoteProviderTests
swift test --filter ECBReferenceFXProviderTests
swift test --filter EncryptedSQLiteLedgerRepositoryTests
./script/run_performance_gates.sh
```

## Beta 官方资讯来源门禁

| 类别 | 要求 |
| --- | --- |
| Legacy preference removal | 启动初始化无条件删除旧 `intelligence.customSources` 偏好，不解码、不迁移、不进入 `configuredSources` |
| Cached-source reconciliation | 新刷新以当前审核目录配置替换缓存中的来源集合，保留官方开关状态，不再请求旧域名 |
| Immutable catalog comparison | 只有当前启用的 `commercialDisplay` 描述与 `OfficialNewsSources.all` 的审核字段精确一致时才获得网络授权 |
| Pre-network rejection | 目录外、同 ID 伪造、端点/许可变更及禁用描述在 DNS 与 HTTP 前失败；测试必须断言 resolver 和 client 的调用数均为零 |

专项命令：

```bash
swift test --filter IntelligenceSettingsTests
swift test --filter HoldingsIntelligenceServiceTests.reconcilesCachedSourcesToConfiguredSources
swift test --filter OfficialNewsSourcesTests
swift test --filter RSSAtomNewsProviderTests.rejectsUnauthorizedSourcesBeforeNetworkAccess
swift test --filter 'IntelligenceSettingsTests|OfficialNewsSourcesTests|RSSAtomNewsProviderTests|SecureFeedURLPolicyTests|EncryptedIntelligenceRepositoryTests|OllamaBriefProviderTests|DistributionArchitectureTests|HoldingsIntelligenceServiceTests'
```

2026-07-12 此前官方资讯边界当时树将设置、审核目录、RSS/Atom、SSRF/DNS、加密情报仓库、loopback-only Ollama、arm64 分发和刷新服务合并为一个专项命令执行；47 项测试、8 个套件、零失败。该专项数值保留为官方资讯边界历史证据，不代表当前顾问契约树的全量计数。覆盖了旧自定义来源删除、缓存来源对账、只启用审核通过且允许商业展示的官方来源、不可变描述精确比较，以及目录外/伪造/变更描述在 DNS 与 HTTP 前拒绝。

2026-07-12 独立安全审查覆盖提交范围 `ecb0031^..f567794`，复核官方来源目录与许可边界、网络前授权、SSRF/DNS/重定向防护、情报密文与密钥隔离、本地 Ollama 边界及云端回退风险；结果为无 Critical、Important 或 Minor 发现。该结论关闭官方来源边界的独立安全审查项，但不替代发行当天来源条款复核、Developer ID/notarization、法律、视觉/键盘或干净 Mac 验收。

## 本地提醒与系统投递门禁

| 类别 | 要求 |
| --- | --- |
| Evidence | 到期/续期日期向后兼容；目标、应急金、配置和过期提醒必须来自现有账本或确定性引擎，无证据不生成 |
| Boundaries | 30 天窗口按本地日历计算；归档实体排除；最多 500 项且排序和稳定 ID 可复现 |
| Product scope | 短期涨跌不触发交易导向提醒；文案只要求复核，不提出具体证券或自动执行动作 |
| Notification privacy | 默认关闭且只在显式操作后请求权限；系统通知只包含待复核数量，不含名称、金额或财务状态 |
| Runtime | 运行时按账本 revision、本地日期和偏好替换下一次通知；退出后不承诺后台更新；登录项状态以 `SMAppService` 为准 |
| Deletion | 彻底删除同时移除摘要通知和登录项；任一系统注册清理失败不得宣称全部成功 |

专项命令：

```bash
swift test --filter 'FinancialReminderEngineTests|ReminderNotificationTests|LaunchAtLoginControllerTests|CompleteLocalDataDeletionTests'
```

## Phase B 必过类别

| 类别 | 要求 |
| --- | --- |
| Golden | CNY 财务健康、盈亏、再平衡、压力情景和版本一报告摘要必须匹配 |
| Boundary | 0 分母、最小币种单位、Decimal 溢出/精度损失、数量上限、日期边界必须有明确结果 |
| Random order | 交易、估值、汇率、风险系列和策略输入乱序后结果不变 |
| Codable | 输入和派生结果往返编码不变；任何公式版本或派生字段篡改必须失败 |
| Migration | schema 2 且无分析输入的旧密文延迟迁移；更旧、未知或损坏 schema 失败关闭 |
| Privacy | 数据文件 owner-only，无明文 sidecar，Keychain 密钥为 when-unlocked device-only |
| Complete deletion | 输入精确短语后停止调度并释放存储；只删除构建隔离的 Application Support 目录、Prism 偏好域、五个精确 Keychain 服务及 Prism 通知/登录项；外部导出不受影响；部分失败必须可见且可重试 |
| Product scope | 不得生成银行/券商直连、自动交易、具体证券推荐、税务申报或家庭多成员能力 |

## 性能基准

Phase B 固定负载：

- 10,000 笔规范化交易，覆盖买入、卖出和费用。
- 5,000 条估值，验证分析日最新估值选择和整体报告生成。
- 在 Apple Silicon Release 构建下记录墙钟延迟和进程峰值常驻内存。

基准结果必须记录测试日期、硬件、Swift 版本、命令、中位延迟、最慢延迟和峰值内存，不只保留“通过”结论。当前基线将在下方表格中写入：

正式性能门只有一个入口：`./script/run_performance_gates.sh`。脚本在内部固定设置 `PRISM_ASSERT_PERFORMANCE=1`，并用五个独立 Release 测试进程依次运行 Phase B、Phase C、资产导入、加密备份和 Phase D 基准；任一进程失败时脚本立即失败。不要用普通 `swift test` 结果代替该脚本。普通全量测试仍执行最大负载的功能正确性断言并打印观测值，但不使用会被其他并行套件污染的墙钟或进程生命周期 `ru_maxrss` 判定发布失败。

| 日期 | 硬件 | 负载 | 延迟 | 峰值内存 | 命令 |
| --- | --- | --- | --- | --- | --- |
| 2026-07-11 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 10k 交易（买/卖/费用）+ 5k 估值，Release，5 次 | 中位 22.476 ms；最慢 22.907 ms | max RSS 69.0 MiB；peak footprint 15.4 MiB | `./script/run_performance_gates.sh` |
| 2026-07-11 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 1k 映射持仓提案 + AppStore/加密 SQLite 原子应用；10k 行情缓存规范化 + 加密 CAS 保存/解密加载，Release，5 次 | 应用刷新中位 20.519 ms、最慢 20.856 ms；加密缓存中位 343.180 ms、最慢 346.181 ms；密文 4,439,002 bytes | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-11 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 600k PBKDF2-HMAC-SHA256 + ChaChaPoly 账本备份往返，Release | seal 91.298 ms；open 90.609 ms；样本密文 2,528 bytes | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-11 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 10k CSV 资产行解析、指纹、提案与单次内存 CAS 应用，Release | 预览 2,280.883 ms；应用 12.664 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-11 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 10k 资讯、50k 关系、365 份简报、500 条 RSS 与五次独立加密缓存往返，Release | 关系中位 1,769.230 ms、最慢 1,773.291 ms；冷加载 1,968.715 ms；RSS 最慢 120.835 ms | 独立进程 max RSS 461,144,064 bytes | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 10k 交易（买/卖/费用）+ 5k 估值，Release，5 次 | 中位 22.452 ms；最慢 23.464 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 1k 映射持仓提案 + 10k 加密行情缓存，Release，5 次 | 应用刷新中位 20.016 ms、最慢 21.087 ms；加密缓存中位 346.145 ms、最慢 347.487 ms；密文 4,439,002 bytes | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 600k PBKDF2-HMAC-SHA256 + ChaChaPoly 账本备份往返，Release | seal 91.320 ms；open 90.848 ms；样本密文 2,524 bytes | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 10k CSV 资产行解析、指纹、提案与单次内存 CAS 应用，Release | 预览 2,262.162 ms；应用 13.987 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 10k 资讯、50k 关系、365 份简报、500 条 RSS 与五次独立加密缓存往返，Release | 关系中位 1,754.502 ms、最慢 1,771.679 ms；简报中位 94.605 ms、最慢 95.994 ms；加密中位 318.430 ms、最慢 322.577 ms；保存中位 305.940 ms、最慢 310.634 ms；加载中位 12.486 ms、最慢 14.247 ms；冷加载 1,965.630 ms；RSS 中位 116.999 ms、最慢 118.526 ms；密文 30,612,498 bytes | 独立进程 max RSS 467,468,288 bytes | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | Builder-only 改动前顾问契约树历史基线；10k 交易（买/卖/费用）+ 5k 估值，Release，5 次 | 中位 22.787 ms；最慢 23.196 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | Builder-only 改动前顾问契约树历史基线；1k 映射持仓提案 + 10k 加密行情缓存，Release，5 次 | 应用刷新中位 20.442 ms、最慢 21.086 ms；加密缓存中位 337.704 ms、最慢 341.581 ms；密文 4,439,002 bytes | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | Builder-only 改动前顾问契约树历史基线；600k PBKDF2-HMAC-SHA256 + ChaChaPoly 账本备份往返，Release | seal 90.458 ms；open 90.940 ms；样本密文 2,612 bytes | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | Builder-only 改动前顾问契约树历史基线；10k CSV 资产行解析、指纹、提案与单次内存 CAS 应用，Release | 预览 2,257.023 ms；应用 12.683 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | Builder-only 改动前顾问契约树历史基线；10k 资讯、50k 关系、365 份简报、500 条 RSS 与五次独立加密缓存往返，Release | 关系中位 1,760.624 ms、最慢 1,781.280 ms；简报中位 90.871 ms、最慢 98.780 ms；加密中位 317.007 ms、最慢 317.826 ms；保存中位 304.152 ms、最慢 305.613 ms；加载中位 12.018 ms、最慢 13.670 ms；冷加载 1,962.071 ms；RSS 中位 115.803 ms、最慢 120.432 ms；密文 30,612,498 bytes | 独立进程 max RSS 466,796,544 bytes | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 当前顾问契约树；10k 交易（买/卖/费用）+ 5k 估值，Release，5 次 | 中位 22.388 ms；最慢 23.434 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 当前顾问契约树；1k 映射持仓提案 + 10k 加密行情缓存，Release，5 次 | 应用刷新中位 20.235 ms、最慢 20.989 ms；加密缓存中位 335.295 ms、最慢 337.550 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 当前顾问契约树；600k PBKDF2-HMAC-SHA256 + ChaChaPoly 账本备份往返，Release | seal 88.708 ms；open 87.882 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 当前顾问契约树；10k CSV 资产行解析、指纹、提案与单次内存 CAS 应用，Release | 预览 2,217.174 ms；应用 12.578 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 当前顾问契约树；10k 资讯、50k 关系、365 份简报与五次独立加密缓存往返，Release | 关系中位 1,761.521 ms、最慢 1,778.961 ms；简报中位 93.328 ms、最慢 96.183 ms；加密中位 316.551 ms、最慢 320.528 ms；保存中位 304.642 ms、最慢 308.737 ms；加载中位 11.905 ms、最慢 13.790 ms；冷加载 1,950.940 ms | RSS 中位 113.678 ms、最慢 115.887 ms；独立进程 max RSS 466,583,552 bytes | `./script/run_performance_gates.sh` |

内存数据来自已缓存 Release 构建的第二次运行，避免把 Swift 编译器的峰值计入应用基准。首次含编译运行的引擎中位延迟为 22.172 ms，与缓存运行一致。

Phase C 基准同样使用已缓存的 Release 测试包。刷新路径覆盖 Provider 分批、提案验证、AppStore 和加密 SQLite 原子写入；缓存路径覆盖生产 ChaChaPoly 密文、CAS、原子文件替换和解密加载。RSS 是对应独立测试进程的保守上界；`peak footprint` 和测试内部墙钟指标用于比较后续回归，不代表 Provider 网络延迟。

## macOS 运行时验收

历史局部基线（2026-07-11，后由此前官方资讯边界当时树的 2026-07-12 包与日志证据取代）：八个已实现工作区按侧栏顺序提供 `⌘1`…`⌘8` 菜单快捷键，映射唯一性和类型安全的选择路由由 `SettingsTests` 覆盖；当时真实进程保持运行。本次当前顾问契约树已重新打包并验证本地包为 arm64-only 且严格签名有效，但没有重新执行真实进程/日志验收。桌面控制桥在验收期间断开，未形成可复核的完整截图与交互记录，因此下列首次引导、精确窗口尺寸、明暗/高对比度、Settings 和完整焦点顺序验收仍均不标记完成。

1. 以全新空账本启动，完成四步首次引导；确认不能绕过保存关闭，引导前没有外部运行时启动，完成后币种与风险画像只增加一个 revision。再以已有账本启动，确认不重复显示。
2. 从加密本地账本启动，确认主窗口、侧边栏和工具栏可用。
3. 添加资产与估值，编辑现金流、目标、投入计划、交易历史和配置区间。
4. 验证分析页的可用/不可用状态、图表顺序、不可逆操作确认和保存后修订刷新。
5. 运行市场、外汇、房产、收支和可选浮动利率压力情景，确认净资产、流动性、缺口、缓冲期和偿债率。
6. 退出并重新打开，确认所有输入仍在本地账本中且没有明文财务数据。
7. 在设置中验证 API Key 仅进入 Keychain，未确认/过期许可显示未授权；持仓情报逐项显示来源、市场时间、获取时间、延迟和许可。
8. 切换前后台、连续 Cmd-R、保存及撤销 Provider 配置，确认旧请求不会覆盖新配置，行情不可用时所有分析入口显示历史估值提示。
9. 在“设置 → 数据”创建 `.prismbackup`，用错误口令确认失败后以正确口令打开；核对摘要，再确认恢复只增加一个本地 revision。取消、错误口令和保存失败均不得改变现有账本。
10. 在资产工作区以标准列与重命名列各导入一个 CSV；确认错误行可导出、可能重复默认不选、重复文件被阻止，且无后续依赖的批次可从“导入历史”整批撤销。
11. 在“设置 → 数据”分别导出 JSON 与 CSV；确认系统保存面板默认扩展名正确、取消不显示错误、界面明确提示文件未加密，并用文本编辑器或电子表格检查内容。
12. 为理财和保险资产录入到期/续期日，建立临近目标、低应急金、越界配置与过期估值；确认提醒中心数量、分组、证据文案和侧边栏徽标同步，短期价格变化不生成交易提示。
13. 在“设置 → 提醒”显式启用通知，确认系统权限只请求一次、通知正文不含名称和金额；修改提醒时间后只保留下一次摘要。再在“设置 → 常规”启用/关闭登录项并核对系统状态。彻底删除应同时清除通知与登录项。
14. 建立类别越界配置，在“分析”确认行动计划；检查计划侧栏选择、任务状态、复盘、策略变更重新确认、归档与空状态。确认复盘明确显示不能归因。
15. 从“财务”菜单和键盘逐项验证 `⌘1`…`⌘8` 与侧栏的总览、资产、分析、情报、计划、报告、提醒、数据质量一致；随后继续 Tab/Shift-Tab 焦点顺序、列表选择和工具栏操作验收。VoiceOver 不属于验收范围。

若机器锁屏或自动化无法读取窗口，只能记录“构建/启动进程验证通过”，不得把视觉和交互步骤标记完成。

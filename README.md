# Prism

Prism 是一款面向 macOS 的本地优先个人财务分析、持仓情报与投资决策支持工具。

项目使用原生 SwiftUI 与 SwiftPM，财务账本、行情缓存和持仓情报分别使用独立的本地加密存储。

## 已实现能力

- 首次启动解释本地存储与外部数据边界，并以一次账本修订保存报告币种与五维风险画像；
- 手工记录存款、股票、基金、理财、债券、不动产等资产，以及负债、估值和交易历史；资产估值的方式、来源和可选备注均可编辑；
- 在资产条目之上手工建立 Institution 与 Account 容器，按机构、账户类型、币种、用途和流动性查看资产；只支持现金资金 Transfer，并分别记录转出和转入金额；
- 选择资产可查看完整的只读估值历史，包括日期、金额、方式、来源和备注；
- 工具栏搜索覆盖资产、经审核的官方资讯、周期报告、财务目标和行动计划；
- 多币种汇总、数据质量、盈亏、收益、风险、压力测试、资产配置与目标计划分析；
- 从经过许可复核的官方 RSS/Atom 来源获取资讯，并按当前持仓类别、币种和宏观主题建立确定性关系；
- 生成每日事实简报，保留来源、原始链接、许可说明和“为什么与你有关”的证据；
- 从 CSV 导入资产快照，支持编码识别、显式列映射、逐行校验、重复提示、错误清单和安全整批撤销；
- 创建带独立口令的 `.prismbackup` 加密账本备份，恢复前显示内容摘要并以单次本地修订原子替换；
- 将完整账本导出为无需 Prism 即可读取的 JSON 或 CSV，保证用户可取回自己的数据；
- 手动生成月报、季报与年度回顾，保存紧凑历史快照并只基于真实归档基线比较；
- 从确定性类别配置偏差创建行动计划，手动更新任务状态，并保存不做执行归因的复盘记录；
- 本地提醒中心覆盖理财到期、保险续期、目标复核、应急金不足、配置越界和数据过期；可选 macOS 通知只显示待复核数量；
- 可显式启用 macOS 登录项，让 Prism 在登录后运行并更新日报与提醒；
- 经审核的官方来源、保留期与独立资讯缓存管理；Beta 不接受任意自定义 RSS/Atom 地址。
- 显式选择 OpenAI 或 DeepSeek，使用各自独立保存的个人 API Key 手动生成脱敏财务顾问报告；也可显式开启仅在应用活动期间运行的北京时间每日自动顾问分析；资讯失败不阻塞纯财务分析；
- 在当前 Mac 的 `advisor-history.enc` 中完整保存最多 5,000 份不可编辑且绝不自动淘汰的顾问报告，支持搜索、备份、恢复，以及单份 Markdown、HTML 和版本化 JSON 历史导出。

Prism 永远不提供银行或券商直连、自动交易、具体证券推荐、税务申报或家庭多成员协作。

## GitHub CI 与内部 Release

以 `master` 为目标的 Pull Request 和 `master` push 会运行 CI。稳定 job 名是 `arm64-release`（Release 测试与 arm64 构建检查）和仅在主分支 push 后审计 PR 关联的 `master-pr-association`。Private + GitHub Free 下，PR-only 只是团队约定，无法作为服务器端强制保护。具体贡献流程见 [CONTRIBUTING.md](CONTRIBUTING.md)。

内部 Release 只从 GitHub Actions 对 `master` 手工触发 `workflow_dispatch`。输入的版本必须与 `Distribution/Info.plist` 一致且不带 `v`；工作流会创建 `v<version>` tag，并生成 arm64 内部测试包 ZIP。该 ZIP 使用 ad-hoc 签名，是非 Developer ID、未公证的内部验证产物，不代表商业发行。可复现的远端验收命令与当前开放状态见 [测试与发布门禁](docs/TESTING.md)。

## 云端财务顾问状态

当前 Beta 已实现显式选择的 BYOK 云端财务顾问。初始不选择 Provider；用户可在“设置 → 云分析”选择固定的 `openai.responses` / `gpt-5.6-sol` 或 `deepseek.chat-completions` / `deepseek-v4-pro`，分别保存和测试自己的 API Key，再在“分析”页手动生成报告。Prism 不开放自定义模型、Base URL 或兼容代理，也不在失败时自动回退到另一 Provider。两个 API Key 使用独立 Data Protection Keychain 项，切换时保留；API 用量和费用计入用户选择的 Provider 账户。

每个 Provider 首次手动使用前都需要单独确认其版本化数据处理和费用披露。用户还可另行显式开启每日自动顾问分析；该功能默认关闭，只在 Prism 活动期间按北京时间调度，不创建常驻后台进程或系统定时任务，不自动重试或发通知。Provider 只能在分析、连接测试和凭证操作均空闲时切换；切换或取消选择会关闭每日自动分析并要求针对新 Provider 重新测试、预览和授权，但不删除 API Key 或历史报告。

发送内容是由受信 Builder 生成的脱敏结构化聚合输入：根版本/修订/公式/报告币种/生成时间/规范摘要/字段清单，白名单匿名指标，匿名 Account 聚合证据，类别配置，匿名目标，确定性类别计划引用，数据缺口、经过 Cloud-Eligible News 三项权限审核的最小资讯事实和置信上限。Prism 不发送资产、Account 或 Institution 名称、金融账号、证券代码、逐账户余额、Transfer 明细、备注、本地路径、API Key 或其他凭据；资讯 URL 与作者也只在本地渲染。当前内置资讯来源的三项云权限全部关闭，因此默认生成纯财务报告。完整发送结构可在应用的顾问说明中展开查看。

OpenAI Responses 请求明确设置 `store:false`、`background:false`、`stream:false` 和空工具列表；这不等同于保证 OpenAI 的所有数据保留均关闭。DeepSeek Chat Completions 请求固定开启 `high` 思考和 JSON Object，既不保存也不展示 `reasoning_content`，且 DeepSeek 稳定接口没有与 `store:false` 等价的数据控制保证。两者都拒绝全部 HTTP 重定向、工具调用和未经本地严格校验的候选；无效响应不保存也不自动重试，全部中文文案和数值由 Prism 在本地确定性渲染。

全部验证后报告以独立加密历史 `Application Support/Prism/advisor-history.enc` 保存在当前 Mac，最多 5,000 份且绝不自动淘汰；达到上限后拒绝新增。完整历史随账本进入协调加密备份及完整可读 JSON，不进入 CSV。单份报告可分别导出为未加密 Markdown 或无脚本、无外部资源的 HTML，完整历史可另行导出为版本化 JSON。首次打开新历史仓库时会把旧 `advisor-latest.enc` 自动迁移一次；损坏迁移失败关闭且保留旧文件。本地模型、Ollama 和资讯 narrative 路径已移除。

## 隐私与数据边界

- 财务账本：`Application Support/Prism/prism.sqlite3`，本地加密 SQLite；
- 行情缓存：`Application Support/Prism/market-cache.enc`，独立密钥；
- 资讯缓存：`Application Support/Prism/intelligence-cache.enc`，独立密钥与 ChaChaPoly；
- 云端顾问报告历史：`Application Support/Prism/advisor-history.enc`，最多 5,000 份、独立密钥与逐记录 ChaChaPoly；
- 正式签名发行包的密钥保存在 macOS Data Protection Keychain 且不通过 iCloud 同步。

数据来源许可记录见 [行情来源](docs/DATA_PROVIDER_LICENSES.md) 与 [资讯来源](docs/compliance/intelligence-sources.md)。

## 首次启动

全新空账本会显示三步引导：确认本地优先与有限网络边界、选择报告币种，以及填写财务承受能力/风险意愿/投资期限/流动性需求/最大可接受回撤。币种和带版本、生效时间的风险画像以一个账本修订原子保存；失败时不会标记完成。任何市场或资讯运行时都在引导完成后才开始准备。已有非空账本会自动迁移完成状态，不会被引导打断。

## 加密备份

在“设置 → 数据”中创建或恢复 `.prismbackup`。备份包含完整财务账本（含 Institution、Account、Asset 归属、Transfer、估值方式、来源和备注）、汇率、分析输入、导入审计、周期报告历史、行动计划历史和完整顾问报告历史；不包含可重建的行情/资讯缓存、本地诊断、Provider API Key、顾问自动化授权/日程/执行日志或应用偏好。口令至少 12 个 UTF-8 字节；Prism 不保存口令，遗失后无法恢复。恢复会先验证并显示摘要，只有再次确认后才将账本与顾问历史整体替换，不自动合并。

## 可读账本导出

“设置 → 数据 → 可读数据导出”提供两个不依赖 Prism 的数据所有权格式：

- 完整 JSON：版本化、排序且带毫秒级 ISO 8601 时间，包含财务账本、Institution、Account、Asset 归属、Transfer、估值方式/来源/备注、汇率、分析输入、导入历史、周期报告、行动计划和完整顾问报告历史；
- 完整 CSV：包含便于电子表格查看的 Institution、Account、Asset、全部估值、Transfer 和负债行，并在 `completeSnapshot` 行的 `detailsJSON` 字段中精确保留完整财务账本；顾问报告历史不进入 CSV。

两个格式都不包含行情/资讯缓存、本地诊断、Provider API Key、顾问自动化状态或应用偏好。它们是未加密明文文件，适合数据检查和迁移，但不能替代可恢复的加密 `.prismbackup`；请只保存到可信位置。CSV 使用 UTF-8、RFC 4180 和 CRLF，并对可能被电子表格解释为公式的文本添加安全前缀。

## 周期报告中心

侧边栏“报告”可手动生成月报、季报和年度回顾。报告会把生成时的净资产、现金流、应急金、目标、资产类别配置、数据质量和风险画像保存为有界的版本化事实，最多保留 120 份，并随加密账本、备份和完整可读导出保存。

第一份同类报告只建立基线；之后才比较两份归档事实。Prism 不会从当前账本反推过去，也不会在没有执行记录时把变化归因于市场、现金流或用户操作。缺少估值、汇率、风险画像、计划执行证据或新鲜数据时，报告会明确显示缺口和“需要补充数据/部分可用”状态。Beta 只在应用运行且用户操作时生成，不承诺关闭后的后台月报。单份报告可导出为未加密 Markdown，文件可能包含敏感财务信息。

## 行动计划与复盘

“分析”只在资产类别超出你设定的配置区间时提供“创建行动计划”。确认页展示创建时占比、区间、类别级差额、优先级、复盘日和目标日；不会推荐具体证券。计划任务状态完全由用户手动标记，最多保留 100 个计划，每个计划最多 24 次复盘；历史进入本地加密账本。

复盘会重新运行相同的确定性分析并比较创建时与当前类别事实。由于 Prism 永远不连接银行或券商，也不读取交易执行证据，复盘明确标示“不能归因”，不会把变化解释为计划效果、市场影响或用户操作。报告币种或配置策略变化后，旧计划保留为历史并要求重新确认。应用运行时可生成复盘提醒；系统通知仍只显示待复核数量。

### 彻底删除本地数据

在“设置 → 数据 → 删除 Prism 本地数据”中输入“永久删除”，可移除当前构建管理的加密账本与报告、行情/资讯缓存、应用偏好，以及 Prism 的账本、缓存和 Provider API Key 钥匙串项目。Prism 会先停止后台刷新并释放本地存储；全部删除成功后应用退出，避免运行时重新创建数据。任一组件失败时会明确显示未完成范围并允许重试，不会宣称删除成功。

该操作不会删除你主动保存到其他目录的 `.prismbackup`、JSON 或 CSV；这些文件不再由 Prism 管理，需要你自行删除。

## 本地提醒与系统通知

侧边栏“提醒”工作区基于本地账本和确定性引擎生成提醒。资产编辑器可为适用类别记录到期日，并为保险现金价值记录续期日；目标、应急金、配置区间和数据新鲜度复用现有分析证据。输出最多 500 项，顺序稳定，不会因短期价格涨跌生成交易导向通知。

应用内提醒始终可用且不需要系统权限。“设置 → 提醒”可由用户显式请求 macOS 通知权限并选择每日时间；锁屏内容只显示待复核事项数量，不包含资产名称、金额或具体状况。Prism 只在运行时重新计算并替换下一次通知，退出后不承诺后台更新。可在“设置 → 常规”启用真实 macOS 登录项。彻底删除本地数据时也会移除 Prism 的待发送/已投递摘要通知和登录项。

## CSV 资产快照导入

在“资产与负债 → 资产”中选择“导入 → 导入资产快照…”，或按 `⌘⇧I`。支持 UTF-8（可带 BOM）以及带 BOM 的 UTF-16 LE/BE；文件必须是普通非符号链接文件，最大 25 MiB。原始文件不会复制进数据库。

必填目标列为 `name`、`category`、`market`、`currency`、`liquidity`、`currentValue`、`valuationDate`；可选列为 `costBasis`、`quantity`、`externalId`。列名不同时可在界面手动映射。字段值约定：

- `category`：`cash`、`deposit`、`stock`、`fund`、`wealthManagement`、`bond`、`realEstate`、`insuranceCashValue`、`pension`、`other`；
- `market`：`mainlandChina`、`hongKong`、`unitedStates`、`notApplicable`；
- `currency`：`CNY`、`HKD`、`USD`；`liquidity`：`high`、`medium`、`low`、`illiquid`；
- 金额和数量使用非负十进制数及英文句点，不使用千位分隔符；`valuationDate` 使用带时区的 ISO 8601，例如 `2026-07-09T12:30:00+08:00`；
- `externalId` 应是同一来源内稳定且唯一的标识。存在时确定重复会跳过；不存在时相同候选指纹会标为“可能重复”，默认不勾选。

解析器最多检查 100,000 条记录，单批最多写入 10,000 个有效资产。错误行不阻止其他有效行导入，并可另存为 UTF-8 CSV。整批写入只增加一个账本修订；撤销也只增加一个修订，但资产被修改，或已增加估值、交易/历史状态后会拒绝撤销。该功能导入的是当前资产与估值快照，不是券商交易流水。

## 开发环境

- Apple Silicon Mac（arm64），macOS 15+
- Swift 6.2+
- Xcode 26+

## 验证

```bash
swift test
swift build -c release
```

当前发布门包含 100 个 Institution、500 个 Account、10,000 条 Transfer 和 5,000 份顾问报告历史的最大负载验证。可复现命令、最新实测和仍开放的人工门禁以 [测试与发布门禁](docs/TESTING.md) 为准；自动化通过不等于 Developer ID、公证、法律或商业发布验收完成。

## 运行

```bash
./script/build_and_run.sh
./script/build_and_run.sh --verify
```

## 本地发行包验证

```bash
./script/generate_app_icon.sh
./script/package_release.sh --local
./script/verify_release_bundle.sh --local dist/release/Prism.app
./script/build_and_run.sh --release
```

`--local` 生成带版本、图标和 Hardened Runtime 的 ad-hoc 签名包。为避免无 provisioning profile 的构建阻塞或误用正式数据，它把账本与缓存隔离到 `Application Support/Prism Development`，并使用仅供开发验证的 owner-only 本地密钥文件；它不能对外分发，也不能替代真实 Data Protection Keychain 验收。Developer ID 签名、公证和干净 Mac 验收流程见 [发行手册](docs/release/developer-id-runbook.md)。隐私政策与 EULA 草案位于 [docs/legal](docs/legal)，正式发布前仍需发行方法律审阅。

详细产品需求见 [Prism 个人财务决策系统需求设计](docs/superpowers/specs/2026-07-10-prism-personal-finance-design.md)。Phase D 发布状态见 [持仓情报与 OpenAI 云端顾问发布门禁](docs/release/phase-d-intelligence-gate.md)。

# Prism

Prism 是一款面向 macOS 的本地优先个人财务分析、持仓情报与投资决策支持工具。

当前定位是**个人 Beta**：由本人维护、编译并在自己的 Apple Silicon Mac 上使用。项目不连接银行或券商，不执行交易，也不提供具体证券推荐、税务申报或多人协作。

> [!IMPORTANT]
> 本仓库由 `@wadesheng` 单独维护。源码公开可见，但**不是开源软件**，不接受外部 Pull Request、功能请求或代码贡献，也不提供可公开使用的二进制发行版。许可边界见 [LICENSE](LICENSE)，错误与支持范围见 [CONTRIBUTING.md](CONTRIBUTING.md)，安全问题请按 [SECURITY.md](SECURITY.md) 私密报告。

## 快速开始

### 环境要求

- Apple Silicon Mac（arm64）
- macOS 26 或更高版本
- Xcode 26 或兼容的 Swift 6.2+ 工具链
- 首次编译需要接受 Xcode License，并确保 `swift --version` 可用

### 开发运行

```bash
./script/build_and_run.sh
```

脚本会停止旧的 Prism 进程、执行 SwiftPM Debug 构建、组装 `dist/Prism.app`，再以前台 macOS 应用方式启动。不要用 `swift run Prism` 作为日常 GUI 启动方式，否则可能缺少完整的应用包元数据、Dock 激活和文件类型注册。

常用模式：

```bash
./script/build_and_run.sh --verify       # 构建、启动并确认只有一个 Prism 进程
./script/build_and_run.sh --debug        # 使用 LLDB 启动
./script/build_and_run.sh --logs         # 启动后查看进程日志
./script/build_and_run.sh --telemetry    # 查看 Prism 子系统遥测
./script/build_and_run.sh --seed-analysis # 载入完整分析开发样例
```

Codex 工作区已通过 `.codex/environments/environment.toml` 将 Run 操作连接到同一脚本。

### 个人日常使用：推荐方案

不向其他人分发时，不需要 Apple Developer Program、Developer ID 或公证。直接生成本机 Release 包：

```bash
./script/package_release.sh --local
./script/verify_release_bundle.sh --local dist/release/Prism.app
open dist/release/Prism.app
```

产物位于：

- `dist/release/Prism.app`
- `dist/release/Prism-<版本>-<构建号>.zip`

只有修改 `Distribution/AppIcon.svg` 后才需要先运行 `./script/generate_app_icon.sh` 重新生成图标。

可以在 Finder 中把 `Prism.app` 拖入“应用程序”目录。以后更新代码时，先创建 `.prismbackup`，重新运行以上命令，再替换旧应用即可；只替换应用包不会主动删除账本。

`--local` 产物使用 ad-hoc 签名和 Hardened Runtime，适合本人在生成它的 Mac 上使用，但不适合上传给其他人。该构建使用隔离且仅当前用户可访问的 `Application Support/Prism Local` 数据目录；账本、行情缓存、资讯缓存、顾问报告和诊断记录保留认证加密格式，但它们的存储密钥、Provider API Key 和顾问回滚状态都保存在同一主 SQLite 数据库中。Prism 运行时不读取或写入 macOS Keychain。

> 密钥与密文位于同一 Application Support 数据空间，因此 AES-GCM/ChaChaPoly 仍能发现错误密钥、篡改和格式损坏，但不再构成独立的静态数据保密边界。应依赖 macOS 用户账户、磁盘加密、owner-only 文件权限和加密备份保护整份本地数据目录；整体复制或回滚该目录也可能同时回滚报告与其 epoch 状态。

> 普通开发包使用 `Prism Development`，本机 Release 使用 `Prism Local`，Developer ID 正式发行包使用 `Prism`；三者不会自动互相迁移。更换构建类型前应先导出加密备份。

## 功能与能力

### 总览与首次设置

- 首次启动说明本地存储和有限网络访问边界；
- 设置报告币种，目前支持 CNY、HKD 和 USD；
- 保存财务承受能力、风险意愿、投资期限、流动性需求和最大可接受回撤；
- 展示总资产、总负债、净资产、账户数量、未归属资产、资产配置和数据质量摘要；
- 只在存在口径兼容的归档周期报告时显示可比净资产变化，不把差值解释为收益。

### 资产、账户、机构与负债

- 手工维护现金、存款、股票、基金、理财、债券、不动产、保险现金价值、养老金和其他资产；
- 记录市场、币种、流动性、数量、成本基础、行情标识、到期日、续期日和当前估值；
- 为估值保存日期、方式、来源和备注，并查看完整只读估值历史；
- 维护共享 Institution，以及银行、证券、现金、电子钱包、退休金和其他 Account；
- 为 Account 设置主币种、主要用途、资金可访问性和可选目标现金上限；
- 展示 Account 派生总额、资产归属、机构/类型/用途分布、集中度事实和现金目标事实；
- 资产可以保持为未归属资产，不要求强制创建 Account；
- 记录信用卡、消费贷、房贷和其他负债，包括余额、利率、月供与到期日；
- 使用归档保留已经参与历史的资产、负债、Account 和 Institution；只有从未被引用的空容器才允许永久删除。

### 现金转账

- 在两个活跃 Account 之间记录已经发生的现金 Transfer；
- 同币种要求转出与转入金额一致，跨币种分别记录两端实际金额；
- Transfer 不绑定具体资产，不改写估值，也不计为收入、支出、收益或净资产变化；
- 已保存记录不可覆盖编辑；更正时作废原记录并新建，审计历史始终保留；
- 支持按日期、来源 Account 和目标 Account 查看历史。

### 对账、复核频率与月末财务基线

- 为现金账户手工录入带日期的余额快照，或通过 CSV 导入现金快照并预览差异；
- 通过证券持仓 CSV 对比数量、成本基础与当前价值，保留逐行匹配、忽略和调整决定；
- 为负债保存不可变的日期余额历史，并以更正记录替代覆盖编辑；
- 所有对账统一经过草稿、确认、部分完成、完成、更正和替代工作流；未解决项不会被静默视为完成；
- 为 Account、负债和未归属资产设置月度、季度、年度或按需复核频率；
- 冻结独立的 Month-End Financial Baseline，保存截止日可用的资产、负债、汇率、覆盖率、来源账本修订和公式版本；
- 不完整或过期基线仍可作为有边界的证据使用，但 Dashboard、预测和报告会持续披露缺口。

### CSV 资产快照导入

- 支持 UTF-8，以及带 BOM 的 UTF-16 LE/BE 文件，单文件最大 25 MiB；
- 支持显式列映射、逐行校验、确定重复跳过、可能重复提示和错误 CSV 导出；
- 必填字段：`name`、`category`、`market`、`currency`、`liquidity`、`currentValue`、`valuationDate`；
- 可选字段：`costBasis`、`quantity`、`externalId`、`accountName`；
- 单批最多写入 10,000 个有效资产，可在导入历史中安全整批撤销；
- 导入的是资产与当前估值快照，不是券商交易流水。

详细字段值和示例约束见导入界面的列映射与预览步骤。

### 本地确定性分析

- 财务健康：应急金月数、负债率、偿债压力和储蓄率；
- 逐资产已实现/未实现盈亏；
- 时间加权收益、资金加权收益、波动率、最大回撤和风险贡献；
- 资产类别集中度，以及基于用户目标区间的配置偏差；
- 用户自定义压力情景：资产价格、汇率、收入、支出、债务利率和一次性开支；
- 数据完整性检查，明确区分阻止计算的必填数据和只影响深度的选填数据；
- 所有结论绑定账本修订、分析日期、报告币种和公式版本。

分析不会把缺失数据猜成零，也不会把集中度、配置差异或压力测试结果自动转化为交易建议。公式说明见 [docs/ANALYSIS_FORMULAS.md](docs/ANALYSIS_FORMULAS.md)。

### 财务目标、行动计划与复盘

- 创建应急金、住房、教育、退休、大额消费和自定义目标；
- 记录目标金额、已准备金额、目标日期、优先级和可接受延期；
- 基于本地事实计算目标进度、里程碑和风险覆盖；
- 只在用户设置的资产类别区间发生偏差时创建行动计划；
- 手工维护计划任务状态，并按当前账本重新复盘；
- 因为 Prism 没有交易执行证据，复盘只比较事实，不把变化归因于计划、市场或用户操作。

### 90 天现金安全

- 在“计划”中记录一次性或周期性的预期现金流入/流出，金额可为确定值或上下界；
- 可为事项关联具体 Account，并将到期事项明确确认为已发生、跳过或改期；系统不会自动把到期视为发生；
- 基于立即可用的高流动现金、明示事项、汇率证据和最近月末基线生成未来 90 天确定性余额区间；
- 分别展示总体现金安全、逐 Account 资金位置、未分配事项和 Data Completeness；
- 总体充足不掩盖单一 Account 的资金位置不足，Prism 也不会自动创建 Transfer、融资或交易；
- Dashboard、Reminder 和 Periodic Report 只引用已保存的预测事实，不在后台静默改写旧结果。

### 长期财富与退休覆盖

- 选择一个 Month-End Financial Baseline，逐项确认当前年龄、退休日期、终点年龄、退休前月投入及增长、退休支出、养老金/长期收入、类别名义收益和独立通胀率；
- 不把当前 CashFlow Profile、90 天现金结余或历史收益自动外推几十年，也不提供隐藏的市场默认值；
- 显式选择资产类别自然漂移，或按已有 Allocation Policy 和固定周期模拟再平衡；模拟不修改真实资产、策略、交易或行动计划；
- 逐项选择要纳入的活跃 Financial Goal；只使用冻结时的未准备缺口，退休目标不会作为第二笔支出；
- 确认后创建不可编辑的 Long-Term Scenario Version；修改必须复制成新版本，并保存父版本与结构化变化字段；
- 本地 Decimal 引擎输出逐年名义/实际净资产、类别构成、投入/收入/支出/目标事件、退休时余额、最早不足年份和终点余额；
- 可在明确上限和 0.01 币种单位收敛规则下，求解终点实际余额不低于 0 所需的月投入区间；无解、已满足、证据不足或非单调都会返回明确状态；
- 比较严格分为“固定基线看假设变化”和“固定情景看财务事实变化”，不把两种原因混成趋势，也不做市场或执行归因；
- 用户显式选择一个主要情景进入 Dashboard；Analysis 展示完整年度结果和限制，提醒与周期报告冻结引用已有 Projection；
- 不输出 Monte Carlo 成功率、财务自由分数、税务结论、证券建议或保证性文案。

### 行情与汇率

- 使用 ECB 参考汇率进行多币种换算；
- 可用个人 Twelve Data API Key 获取支持市场的报价；
- API Key 保存在构建隔离且 owner-only 的主 SQLite 数据库，不使用 macOS Keychain；
- 报价、汇率、时间、来源和缓存状态都作为证据展示；
- 缺少授权、凭据、汇率或新鲜数据时 fail closed，并明确说明哪些计算仍在使用历史账本估值。

Twelve Data 还要求在“设置 → 行情”中保存许可/合同信息、获准市场和展示授权确认。来源边界见 [docs/DATA_PROVIDER_LICENSES.md](docs/DATA_PROVIDER_LICENSES.md)。

### 持仓情报与每日简报

- 只从内置且经过许可复核的官方 RSS/Atom 来源获取资讯；
- 按资产类别、币种、市场和宏观主题建立本地确定性关系；
- 去重并保存来源、原始链接、许可说明、已读状态和“为什么与你有关”；
- 生成有界的每日事实简报，区分来源事实、资产关系和情景推断；
- 支持按标题、来源和关联原因搜索；
- 可配置保留期并单独清除资讯缓存、已读状态与简报；
- 当前 Beta 不接受任意自定义 RSS/Atom 地址。

来源与许可状态见 [docs/compliance/intelligence-sources.md](docs/compliance/intelligence-sources.md)。

### BYOK 云端财务顾问

- 初始不选择任何云端 Provider，完全可只使用本地分析；
- 可显式选择 OpenAI Responses / `gpt-5.6-sol` 或 DeepSeek Chat Completions / `deepseek-v4-pro`；
- 两个 Provider 的个人 API Key 以不同记录保存在主 SQLite 数据库，失败时不会自动切换；
- 首次使用每个 Provider 前分别确认数据发送边界和个人 API 费用；
- 手动生成报告，或另行授权仅在 Prism 活动期间运行的北京时间每日自动分析；
- 发送内容由受信 Builder 生成，只包含脱敏、匿名、聚合的财务证据；
- 不发送资产、Account 或 Institution 名称、金融账号、证券代码、逐 Account 余额、Transfer 明细、备注、本地路径或凭据；
- 资讯只有在针对当前 Provider 的云端使用、长期证据保存和导出权限全部通过时才会发送；否则降级为纯财务分析；
- 响应必须通过本地严格结构校验，无效响应不保存、不自动重试；
- 报告历史最多 5,000 份，不可编辑且绝不自动淘汰；达到上限后停止生成，直到用户明确删除。

OpenAI 请求固定使用 `store: false`、`background: false`、`stream: false` 和空工具列表；这不等同于承诺 Provider 完全不保留数据。DeepSeek 稳定接口没有与 `store: false` 等价的控制。实际数据处理仍受所选 Provider 当时的条款约束。

完整顾问报告历史支持备份、恢复、搜索，以及单份 Markdown、HTML 和版本化 JSON 导出。每日自动顾问分析默认关闭，且只有 Prism 正在活动时才会检查当天任务。

### 周期报告、提醒、搜索与诊断

- 手动生成月报、季报和年度回顾，最多保留 120 份；
- 单份周期报告可导出 Markdown；
- 本地提醒覆盖到期/续期、目标复核、应急金、配置越界、对账频率、现金事项确认、现金不足、长期基线过期、情景复核和长期投入缺口；
- 可选 macOS 通知只显示待复核数量，不显示资产名称或金额；
- 可显式启用登录项；Prism 退出后不承诺继续刷新、生成报告或重排通知；
- 工具栏搜索覆盖资产、Account、Institution、对账历史、现金事项、长期情景、顾问报告、官方资讯、目标、行动计划和周期报告；
- 本地诊断只保存固定事件、结果和失败分类，不保存金额、持仓、名称、路径或原始错误。

## 数据、备份与隐私

### 本地存储

| 数据 | 本机 Release 位置 | 说明 |
| --- | --- | --- |
| 主数据库 | `~/Library/Application Support/Prism Local/prism.sqlite3` | 财务账本，以及原 Keychain 中的存储密钥、Provider API Key 和顾问 epoch 状态 |
| 行情缓存 | `~/Library/Application Support/Prism Local/market-cache.enc` | 认证加密格式；密钥在主数据库 |
| 资讯缓存 | `~/Library/Application Support/Prism Local/intelligence-cache.enc` | ChaChaPoly 格式；密钥在主数据库 |
| 顾问报告历史 | `~/Library/Application Support/Prism Local/advisor-history.enc` | 逐记录 ChaChaPoly 格式；密钥与 epoch 状态在主数据库 |
| 本地诊断 | `~/Library/Application Support/Prism Local/diagnostics.enc` | 最近 100 条最小化事件；密钥在主数据库 |

Debug/E2E 构建继续使用 `~/Library/Application Support/Prism Development`，Developer ID 正式发行构建使用 `~/Library/Application Support/Prism`；三种构建都采用同一“主 SQLite 数据库保存运行时秘密”的架构，且数据根目录互相隔离。应用偏好保存在 macOS 用户偏好系统中；Provider API Key 不进入备份、可读导出、缓存或日志。

### 加密备份

在“设置 → 数据”创建 `.prismbackup`：

- 使用至少 12 个 UTF-8 字节的独立口令；
- 包含完整账本、Account/Institution/Transfer、对账与更正历史、复核频率、月末基线、现金事项/展开/预测、长期情景/投影/求解、分析输入、导入审计、周期报告、行动计划和完整顾问报告历史；
- 不包含行情/资讯缓存、本地诊断、Provider API Key、自动分析授权和应用偏好；
- 恢复前先验证并显示摘要，确认后原子替换当前账本和顾问历史，不自动合并；
- Prism 不保存备份口令，遗失后无法恢复。

### 可读导出

“设置 → 数据”还可导出：

- 完整 JSON：版本化、可重新解析，包含完整账本和顾问报告历史；
- 完整 CSV：适合电子表格查看，包含 Institution、Account、Asset、估值、Transfer、负债、对账、月末基线、现金事项/预测和长期情景/逐年投影/资金求解；不包含顾问报告历史；
- 顾问报告：单份 Markdown、无脚本/无外部资源的 HTML，或完整版本化 JSON 历史。

这些导出是未加密明文，只应保存到可信位置，不能替代 `.prismbackup`。

“删除 Prism 本地数据”会删除当前构建管理的完整 Application Support 数据目录（包括主数据库中的所有密钥与凭据）、偏好、通知和登录项，然后退出应用；不会删除已经保存到其他目录的备份或导出文件。

## 编译与验证

### SwiftPM 产品

`Package.swift` 定义一个 macOS 26+ 可执行产品：

```text
Prism
├── executable target: Prism
└── test target: PrismTests
```

依赖均为系统框架/库：SwiftUI、SQLite、ServiceManagement 和 UserNotifications；项目没有第三方 Swift Package 依赖。

### 基础命令

```bash
swift build
swift test
swift build -c release --arch arm64
```

正式合入与发行前建议：

```bash
swift test -c release --no-parallel
./script/run_performance_gates.sh
git diff --check
```

当前容量与性能门包含 100 个 Institution、500 个 Account、10,000 条 Transfer、10,000 项资产分析输入、20 年月末基线、1,000 个现金事项的 90 天展开、100 年长期投影、1,000 份长期投影和 5,000 份顾问报告历史。

更完整的专项门禁、Sanitizer、性能基线和历史证据见 [docs/TESTING.md](docs/TESTING.md)。

## 打包与发布

### 三种本地打包状态

| 目标 | 命令 | 适用范围 |
| --- | --- | --- |
| 本人本机使用 | `./script/package_release.sh --local` | 推荐；ad-hoc 签名，不需要开发者证书 |
| Developer ID 签名检查 | `./script/package_release.sh --sign "$IDENTITY" "$PROVISIONING_PROFILE"` | 尚未公证，不应对外发布 |
| 签名并公证 | `./script/package_release.sh --notarize "$IDENTITY" "$PROVISIONING_PROFILE" "$NOTARY_PROFILE"` | 仍需干净 Mac 验收后才能公开分发 |

所有模式都会：

1. 读取 `Distribution/Info.plist` 中的版本和构建号；
2. 以 Release + arm64 编译；
3. 组装标准 `Prism.app`、图标和 `.prismbackup` 文件类型声明；
4. 启用 Hardened Runtime 并完成对应签名；
5. 校验包结构、架构、权限、签名与 entitlement；
6. 生成带版本号的 ZIP。

### 个人使用的版本发布流程

1. 在“设置 → 数据”创建新的 `.prismbackup`；
2. 更新 `Distribution/Info.plist` 的 `CFBundleShortVersionString` 和 `CFBundleVersion`；
3. 运行 `swift test -c release --no-parallel`；
4. 运行 `./script/package_release.sh --local`；
5. 运行 `./script/verify_release_bundle.sh --local dist/release/Prism.app`；
6. 启动新包并检查账本打开、备份创建/恢复预览、行情/资讯降级和所用云端 Provider；
7. 用新 `Prism.app` 替换“应用程序”目录中的旧版本，并保留 ZIP 作为本版本归档。

这已经覆盖当前“仅本人使用”的发布需求。Developer ID、公证、法律审阅和干净 Mac 验收可以继续延后。

### GitHub Release 验证

`.github/workflows/release.yml` 支持从 `master` 手工触发 `workflow_dispatch`：

- 输入版本必须与 `Distribution/Info.plist` 一致，且不带 `v`；
- 要求目标提交已有成功的 `master` CI；
- 运行 GitHub 自动化与分发专项测试；
- 生成并解压校验 arm64、ad-hoc 签名的本机测试 ZIP；
- 仅在 job summary 记录校验结果和 SHA-256。

工作流只有 `actions: read` 与 `contents: read` 权限，不上传 artifact，不创建或移动 tag，也不创建、更新或上传 GitHub Release。runner 上的临时 ZIP 会随 job 结束删除。

以 `master` 为目标的所有者 Pull Request 和 `master` push 会运行 CI。稳定 job 名是 `arm64-release`（Release 测试与 arm64 构建检查）和 `master-pr-association`（仅在主分支 push 后审计 PR 关联）。公开仓库的 `master` ruleset 强制 PR、`arm64-release`、squash-only 与线性历史，并禁止 force-push 和删除。

仓库不接受外部 Pull Request。公开 Issues 只接收错误、兼容性和一般支持问题；功能请求、路线图提案和任务认领不在受理范围。安全问题使用 GitHub 私密漏洞报告。

准备向其他 Mac 或其他用户分发时，再按 [Developer ID 发行手册](docs/release/developer-id-runbook.md) 完成签名、公证、stapling、Gatekeeper 和干净 Mac 验收。

## 使用建议

1. 先完成首次引导并选择长期使用的报告币种；
2. 建立 Institution 和 Account，再录入或导入资产；确实无法归属的资产可以留空；
3. 为重要 Account、负债和未归属资产设置复核频率，完成首次对账并冻结最近月末财务基线；
4. 在“计划”录入未来 90 天的明确现金事项，在“分析”生成现金安全预测；
5. 需要退休规划时，在“计划 → 长期财富”逐项确认假设、冻结情景、生成投影并选择主要情景；
6. 补齐估值、汇率、现金流、交易历史和配置区间后再解读分析；
7. 至少保留一份可恢复的 `.prismbackup`，并把备份口令放在独立的密码管理器中；
8. 云端顾问保持关闭，直到确实需要且已理解 Provider 数据与费用边界；对账、现金与长期规划数据不会进入当前云端请求；
9. 每次升级前备份，升级后先做恢复预览和关键数据抽查；
10. 不把明文 JSON、CSV、Markdown 或 HTML 导出同步到不可信位置。

## 项目边界

Prism 明确不提供：

- 银行、电子钱包或券商账号直连与自动同步；
- 自动交易、调仓执行或具体证券买卖建议；
- 对市场走势、收益或风险的保证；
- 税务计算、报税或法律意见；
- 家庭账本、多用户权限或云端协作；
- 应用退出后的常驻后台调度保证；
- 对不完整、过期或无法验证的数据进行静默推断。

详细产品设计见 [Prism 个人财务决策系统需求设计](docs/superpowers/specs/2026-07-10-prism-personal-finance-design.md)。隐私政策与 EULA 草案位于 [docs/legal](docs/legal)；在当前个人使用阶段仅作为产品边界记录，不代表已经完成商业发行法律审阅。

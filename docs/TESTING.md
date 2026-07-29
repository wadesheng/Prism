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

## 分析工作区完整 Debug 数据

```bash
./script/build_and_run.sh --seed-analysis
```

该命令使用独立的 `Application Support/Prism Analysis QA` 数据目录，不读取或覆盖日常
Debug 使用的 `Prism Development` 账本。每次启动会恢复固定的完整分析账本，覆盖财务
健康、目标投影、收益与风险、逐资产盈亏、集中度与配置偏差、压力测试、完整月末基线、
三个未来现金事项及 90 天现金安全预测，以及包含持续投入、目标支出和定期模拟再平衡的
30 年长期财富投影。退出该模式后，普通 `run` / `--verify` 仍使用原 Debug 数据目录。

## 五场景视觉发布门

```bash
./script/build_and_run.sh --scenario empty
./script/build_and_run.sh --scenario partial
./script/build_and_run.sh --scenario complete
./script/build_and_run.sh --scenario stale
./script/build_and_run.sh --scenario cloud-unavailable
```

五个命令分别恢复固定的空账本、部分数据、完整数据、数据过期和云端不可用场景，
并继续使用与日常 Debug 隔离的 `Prism Analysis QA` 数据目录。每次启动都会恢复对应
账本并清空顾问报告样例历史；`cloud-unavailable` 保留完整本地数据，但让连接测试和
生成请求确定性返回“服务暂时不可用”，用于确认本地摘要、计划和记录不受影响。
`--seed-analysis` 继续作为 `--scenario complete` 的兼容别名。

月度复核的人工计时使用独立辅助场景，避免当前日期或既有基线让流程不可重复：

```bash
./script/build_and_run.sh --scenario monthly-review
```

该场景准备一个账户、一项未归属资产和一笔负债，三者都在 2026 年 6 月到期，
且尚未生成 6 月基线。它用于验证开始、暂停、重启恢复、补充事实、完成、
冻结月末基线和生成周期报告的完整路径，不替代上面的五场景视觉矩阵。

## 当前 GitHub 治理与验证边界

自 2026-07-28 起，仓库公开可见但不是开源项目，只由 `@wadesheng` 开发。
公开 Issues 只接收错误、兼容性和一般支持问题；外部 Pull Request、功能请求和
代码贡献不在受理范围。

`master` ruleset 强制 Pull Request、`arm64-release`、squash-only 和线性历史，
并禁止 force-push 与删除。因为仓库只有一位开发者，不要求无法满足的自我审批。
`master-pr-association` 继续作为合入后的纵深审计。

`.github/workflows/release.yml` 是只读的 Release 验证工作流。它要求精确 SHA 已有
成功的 `master` CI，再运行发布专项测试、打包并解压校验本机 ad-hoc arm64 ZIP。
它不上传 artifact，不创建或移动 tag，也不创建、更新或上传 GitHub Release。

当前手工验证命令：

```bash
gh workflow run release.yml --ref master -f version=0.3.0
```

## 历史 GitHub Actions 远端验收（2026-07-13）

2026-07-13 已完成从 PR 合入、`master` 全量 CI、内部 Release 到重复版本 fail-closed 的真实远端验收。以下链接和标识均来自 GitHub 远端状态，不以本地结果替代 Actions 证据。

### 治理与主分支 CI

| 变更 | Pull Request | 合入后的 `master` CI | 结果 |
| --- | --- | --- | --- |
| 仓库治理、CI 与内部 Release 基线 | [#1](https://github.com/wadesheng/Prism/pull/1) | [29233865508](https://github.com/wadesheng/Prism/actions/runs/29233865508) | 成功 |
| 私有仓库 tag/Release 检查改为认证 API | [#2](https://github.com/wadesheng/Prism/pull/2) | [29237013970](https://github.com/wadesheng/Prism/actions/runs/29237013970) | 成功 |
| 方案 A：精确提交 CI 门禁与 Release 专项测试 | [#3](https://github.com/wadesheng/Prism/pull/3) | [29244635549](https://github.com/wadesheng/Prism/actions/runs/29244635549) | 成功 |

`v0.1.0` 所测试并发布的 `master` 输入提交为 `256eb687a778b5cb3b9bb431c43bd6c172cf2f3d`。run 29244635549 的 `arm64-release` 与 `master-pr-association` 两个 job 均成功；其中全量 Release 测试为 **967 项测试、108 个套件、零失败**，arm64 构建检查通过。

CI 在以 `master` 为目标的 Pull Request、`master` push 和手工触发时运行。稳定 job 名及预期如下：

- `arm64-release`：在 macOS runner 上执行 `swift test -c release`，构建并确认可执行文件只有 arm64 架构；
- `master-pr-association`：仅在 `master` push 后检查该提交是否关联已合并 PR。

当时仓库还是 Private + GitHub Free，不能为私有仓库启用 protected branches 或 rulesets；因此当时的 `master-pr-association` 只是事后失败告警。该限制不再描述当前公开仓库：现行 `master` ruleset 提供服务器端门禁，关联审计保留为纵深检查。

PR 与主分支 CI 的可复现检查命令：

```bash
gh pr checks <PR-number-or-URL> --watch --fail-fast
gh run list --workflow ci.yml --branch master
```

如果当前分支已经关联目标 Pull Request，也可以省略 `<PR-number-or-URL>`，直接运行 `gh pr checks --watch --fail-fast`。

以下命令和三个输入只记录 2026-07-13 当时的发布工作流，现行工作流已由上面的只读验证命令取代：

```bash
gh workflow run release.yml --ref master -f version=0.1.0 -f prerelease=true
```

该历史命令不得再用于现行工作流；保留它只是为了复核当时的 Actions 证据。

### 历史失败与方案 A 收口

| Release run | 结果 | 远端副作用 |
| --- | --- | --- |
| [29234271942](https://github.com/wadesheng/Prism/actions/runs/29234271942) | metadata 阶段访问私有仓库 tag 时认证失败 | 未创建 tag 或 Release |
| [29237059893](https://github.com/wadesheng/Prism/actions/runs/29237059893)，attempt 1/2 | 两次均在全量测试的 `EncryptedSQLiteLedgerRepositoryTests` 并发 first-open 场景触发 `corruptState`；966/967 通过 | 两次均未创建 tag 或 Release |

方案 A 不把失败的 Release 全量测试误当成通过：Release 必须先找到与待发布 `master` **精确 SHA** 对应的成功 `push` CI，再运行发布契约和分发专项测试。最终 [Release run 29245292726](https://github.com/wadesheng/Prism/actions/runs/29245292726) 成功；精确 SHA 门禁唯一接受并记录了 run 29244635549。`GitHubAutomationArchitectureTests` 6 项、`DistributionArchitectureTests` 9 项均通过，metadata、CI 门禁、专项测试、打包、解压验证、Actions artifact 上传和 GitHub Release 发布步骤全部成功。

### `v0.1.0` 产物证据

- Release：[Prism v0.1.0](https://github.com/wadesheng/Prism/releases/tag/v0.1.0)，release ID `353105059`，prerelease 为 `true`、draft 为 `false`；tag `v0.1.0` 精确指向 `256eb687a778b5cb3b9bb431c43bd6c172cf2f3d`。
- 历史 GitHub Release asset（已于 2026-07-28 撤回）：ID `475404227`，`Prism-0.1.0-1.zip`，`7,105,557` bytes，SHA-256 `cb9256a7cdfcc1a7515a7bb100abc66bfb264d50a0681350ed9d8f94894f67bc`。
- GitHub Actions artifact：`Prism-0.1.0-1-arm64-internal`，ID `8277332018`，`7,061,608` bytes，digest `sha256:0cf6be8c93165d71de10d8074aad6c803c9eebdaa63130dc878a398733a7c4a2`。Actions artifact 是保留 30 天的工作流产物，与上面的长期 Release asset 是两个独立对象，大小与摘要不应混用。
- 对 Release asset 的独立下载验证使用标准 `unzip` 成功；归档中只有一个 `Prism.app`，没有路径穿越、AppleDouble 或符号链接条目。`verify_release_bundle.sh --local`、严格 codesign 检查均通过，Mach-O 架构精确为 `arm64`；签名是 ad-hoc 且启用 Hardened Runtime。

[重复版本 run 29246032779](https://github.com/wadesheng/Prism/actions/runs/29246032779) 在 metadata 阶段因 tag 已存在而失败，CI 门禁及后续测试、打包、上传、发布步骤全部跳过。复核后原 tag、Release、draft/prerelease 状态、asset ID、大小和 SHA-256 均未变化，证明重复 version fail-closed，没有覆盖既有产物。

> 2026-07-28 治理更新：上述 asset 作为历史发布证据保留在本文档中，但文件已从 v0.1.0 Release 删除；`Prism-0.2.0-2.zip` 亦于同日从 v0.2.0 Release 删除。两个 tag 与 Release 页面继续保留，页面仅剩 GitHub 自动生成的源码归档，并已注明仅作历史构建记录且未授予公开分发许可。

2026-07-13 的旧 Release 工作流会在 metadata 阶段检查版本、tag 与既有 Release。重复 version 必须 fail-closed，不得覆盖既有 tag、Release 或附件；当时的成功路径会生成 `v<version>` tag 和 arm64 ad-hoc 内部 ZIP。当前工作流已改为只读验证，不创建 tag、Release、附件或持久化 artifact。历史内部 ZIP 是非 Developer ID、未 notarized 的测试产物，不是商业发行证据。若工作流报告可能部分失败，必须人工核对远端 tag、Release 的 draft/prerelease 状态及附件；调查完成前不得移动 tag，也不要假设自动清理已经发生。

## 多 Provider BYOK 云端顾问门禁

当前 Beta 已实现显式选择 OpenAI 或 DeepSeek 的手动与显式授权每日财务顾问：两个 Provider 的独立数据库凭据记录、固定 `openai.responses` / `gpt-5.6-sol` 与 `deepseek.chat-completions` / `deepseek-v4-pro`、严格 Candidate、本地确定性模板渲染、匿名 Account 聚合证据、Provider 级合格 Daily Brief 事实联合分析、完整加密报告历史、版本化授权、北京时间应用内调度和最近 30 天最小执行日志。初始不选择 Provider，不开放自定义模型；OpenAI API 根地址可选且留空使用官方默认值，DeepSeek 地址固定。两者都不自动回退，也没有 Ollama、本地模型、常驻后台进程、系统定时任务或自动重试。

真实 BYOK 人工验收必须使用独立的临时 Application Support 根目录和临时主 SQLite 数据库。该数据库同时隔离 OpenAI 凭据、DeepSeek 凭据和云报告 epoch 状态；两个 Provider 的凭据仍是不同记录。验收结束必须通过 UI 分别删除 API Key，并删除完整临时应用数据目录；任何日志和证据都不得记录 Key、Authorization、请求/响应正文、DeepSeek `reasoning_content` 或真实财务数据。此路径只证明个人 Beta 功能级真实 API 闭环，不替代 Developer ID、公证、owner-only 权限或干净 Mac 验收。

ADR 0046 已取代 Prism 运行时使用 Keychain 的设计。本文后续出现的 Keychain 测试数量、任务名称和历史审查结论只描述当时提交树的证据，不代表现行存储边界；现行测试必须证明应用运行时不调用 Keychain，原 Keychain 值全部存入当前构建 owner-only 的主 SQLite 数据库。

| 类别 | 要求 |
| --- | --- |
| Privacy projection | `AdvisorInputBuilder` 只能投影稳定聚合事实。Account 只允许活跃/机构/空账户计数、未归属占比、Type/Purpose 聚合占比、最大 Account/Institution 占比及不透明证据 ID、具备用户目标与完整证据时的 Cash Above Target 聚合，以及估值/汇率覆盖；缺失可选证据时保持缺失并记录 data gap，不伪造指标、提案、Account 洞察或资讯引用。依 ADR 0022 保留 Possible Duplicate Pair 的静态白名单；当前活跃账户名称唯一约束使该条件不可达，因此 Builder 暂不产出恒为 0 的事实 |
| Complete disclosure | UI 必须披露完整字段路径、字段值类型和允许的匿名 metric ID，并明确请求会发送这些字段对应的脱敏数值、日期、布尔值和枚举状态，而不只是项目数量。UI 不承诺、也不展示本次请求的当前 exact 数值预览。覆盖范围包括根版本/修订/公式/币种/日期/摘要/字段清单，基础财务指标、Account 静态指标与不透明证据 ID 模式、类别配置字段、匿名目标字段、确定性提案引用字段、数据缺口、Cloud-Eligible News 最小事实和置信上限。字段路径、指标 ID、Builder allowlist 与 UI 列表必须来自同一个 `AdvisorAnalysisInputDisclosure` 注册表，禁止维护会漂移的第二份 UI 清单 |
| Forbidden fields | 规范输入和最终 HTTP 请求体的负面测试必须排除资产、负债、目标、Account 与 Institution 名称，金融账号，证券标识，估值来源/备注，汇率来源，内部 UUID，逐 Account 余额，Transfer 明细及原始/归一化金额，本地路径、API Key、Authorization header，以及 `portfolioInput`、`canonicalInput`、`entityID`、`instrumentIdentifier`、`orderedTransactions`、`allocationPolicyID`、`snapshot`、`portfolioAnalysis` 等内部结构名 |
| Trust boundary | 根 `AdvisorAnalysisInput` 只有受信 `AdvisorInputBuilder` 持有内部构造授权，类型仅 `Encodable` 且不实现 `Decodable`，外部 JSON 因而不能构造或恢复受信根。Provider JSON 只能先严格解码为 `AdvisorReportCandidate`；候选的结构有效性不授予引用权限。只有以创建候选时的精确受信输入建立证据目录，并校验 revision、formula、input digest、metric/news/proposal 引用、置信度和独立请求/响应模型审计后，才能得到验证后的 `AdvisorReport`。从持久化解码时也必须重新对相同受信输入授权，候选或自洽伪造目录不能成为信任根 |
| Provider request | OpenAI 留空 API 根地址时使用 `https://api.openai.com/v1/responses`，并以 `/models/gpt-5.6-sol` 测试官方连接；自定义根地址接受 HTTP 或 HTTPS 且不得包含凭据、查询参数或片段，再派生 `/responses` 与 `/models`，从有界模型列表严格确认 `gpt-5.6-sol` 存在。HTTP 明文风险必须在设置和确认流程可见，Debug 与发行包元数据必须允许相应请求。地址变化必须撤销连接成功状态、OpenAI 使用确认与每日自动授权。Provider/模型仍固定为 `openai.responses` / `gpt-5.6-sol`，请求必须含 `store:false`、`stream:false`、空 `tools`、medium reasoning 和 strict JSON Schema，并且不得包含 `background` 字段。动态 Schema 只暴露当前输入中满足本地模板语义的证据 ID；合法唯一的引用与段落在信任边界排序，重复、未知或语义不符仍 fail closed。兼容 Responses 封装可携带已审核的扩展元数据、空 reasoning content 和有界不透明 encrypted_content，但原始 reasoning 不解析、不展示、不保存。DeepSeek 固定 `https://api.deepseek.com/chat/completions`、`deepseek.chat-completions` / `deepseek-v4-pro`。两者均拒绝重定向和超限输入/请求。资讯必须按目标 Provider 同时满足云端处理、长期证据保留、导出署名三项权限；原始 URL、作者、来源自由文本名称、许可文本、抓取元数据和未获准资讯必须排除 |
| Provider response | 最多 128 KiB；重复键、未知 envelope、非 JSON、非成功终态、refusal/incomplete、消息结构异常、工具输出、模型不匹配或 Candidate 不合法全部 fail closed。DeepSeek 仅解析最终 `content`，不得保存或显示 `reasoning_content`。日志和 UI 不暴露原始正文、响应 ID 或密钥；任一 Provider 失败都不重试也不回退 |
| Local publication | Candidate 只能选择闭集模板和当前输入中的受信 ID；所有中文显示文本与数值在本地确定性渲染。Account 模板使用 renderer v2；已发布 renderer v1 的 23 项 literal 与组件 ID golden 保持冻结并可恢复旧报告。Account/Institution 名称仅在本地按不透明证据 ID 解析，并随最终报告保存生成时不可变快照；后续改名不得回写旧报告。无 Account 或覆盖不足时必须显式降级，不得编造账户洞察。生成前后重检同一账本修订和输入摘要，只有验证后报告可发布 |
| Encrypted history | `advisor-history.enc` 保存最多 5,000 份不可编辑、可明确删除的最终报告，使用主数据库中的专用密钥且绝不自动淘汰；不保存失败 Candidate、原始输入或请求/响应正文。完整历史进入口令保护备份与版本化 JSON，单份可导出 Markdown/HTML，但不进入 CSV。错误密钥、篡改、未知版本和容量越界 fail closed；因报告 epoch 与密钥和报告目录处于同一整体回滚单元，不得把完整 Application Support 目录回滚宣称为可独立检测 |
| Advisor lifecycle | 手动与自动请求共用 single-flight；分析、连接测试或凭证操作期间禁止切换 Provider。切换或取消选择会关闭每日自动分析并要求新 Provider 重新测试、预览和授权，但保留另一把 Key 与统一历史。请求发送前先持久化最小执行记录；备份、恢复、Key 删除与彻底删除必须遵守 single-flight 和晚到任务隔离。彻底删除当前构建的完整 Application Support 数据目录，从而同时删除 OpenAI Key、DeepSeek Key、报告历史/密钥、epoch、授权、时间设置和执行日志 |
| Data controls truth | OpenAI 的 `store:false` 必须在请求和 UI/文档披露中一致，且不得声称关闭了 OpenAI 的全部数据保留；DeepSeek 不得宣称存在等价保证，必须链接并披露其开放平台条款与隐私政策 |
| Confidence | `maximumAllowedConfidence = min(completeness, freshness, consistency)`。完整/部分/降级完整性上限为 0.8/0.6/0.35；关键缺估值或汇率、过期估值、正常新鲜度上限为 0.35/0.5/0.8；无缺口、计算不可用或缺压力测试、其他缺口的一致性上限为 0.8/0.5/0.6。验证后的报告置信度不得超过该上限 |

可复现专项命令：

```bash
swift test --filter AdvisorAnalysisInputTests
swift test --filter AdvisorAccountEvidenceTests
swift test --filter AdvisorReportDomainTests
swift test --filter AdvisorInputBuilderTests
swift test --filter OpenAIAdvisorCredentialStoreTests
swift test --filter OpenAIResponsesAdvisorProviderTests
swift test --filter EncryptedLatestAdvisorReportRepositoryTests
swift test --filter AdvisorAnalysisServiceTests
swift test --filter AdvisorAnalysisControllerTests
swift test --filter AdvisorDailyAutomationTests
swift test --filter AdvisorRuntimeLifecycleTests
swift test --filter AdvisorAnalysisPresentationTests
```

## Issue #22 集成收口门禁

本轮不重复实现前置 Issue 已完成的单项能力，而是用三个高层测试 seam 验证它们在真实边界上能够共同工作：

| 高层 seam | 集成证据 |
| --- | --- |
| `AppStore` + `LedgerRepository` | Account/Institution/Transfer 的完整所有权链路、旧账本兼容、容量上限、CAS/原子失败、备份恢复和可读导出由 Account 生命周期、Transfer、数据所有权与最大负载测试共同覆盖 |
| `AdvisorAnalysisController` + `AdvisorAnalysisService` | 匿名 Account 证据、Cloud-Eligible News 联合输入及资讯失败降级、严格 Candidate 验证、不可变历史、Markdown/HTML/版本化 JSON 导出由顾问输入、资讯证据、服务、历史仓库与导出测试共同覆盖 |
| `AppBootstrap` + lifecycle | 首次打开新仓库时旧 `advisor-latest.enc` 成功迁移一次，损坏迁移失败关闭；显式授权、北京时间调度、排除后台/重试/通知、重启、协调备份恢复与彻底删除由启动和运行时生命周期测试共同覆盖 |

隐私负面门必须证明云请求排除 Account/Institution 名称、金融账号、逐 Account 余额、Transfer 明细、资讯原始 URL/作者及未获准资讯，同时只允许有界标题/截断摘要和关系类型/强度/匿名敞口引用。生产目录中任何资讯来源只要三项云许可未全部完成就保持禁用；文档门禁确保 README、隐私政策、EULA、来源合规记录和发布说明与代码同步。专项命令：

```bash
swift test --filter 'AccountDataOwnershipCapacityTests|AccountTransferBenchmarkTests'
swift test --filter 'AdvisorAccountEvidenceTests|AdvisorNewsEvidenceBuilderTests|AdvisorAnalysisServiceTests|AdvisorReportExportTests'
swift test --filter 'AppBootstrapTests|AdvisorDailyAutomationTests|AdvisorRuntimeLifecycleTests|DistributionArchitectureTests'
swift test --filter AdvisorReportHistoryBenchmarkTests
```

2026-07-13 云端顾问 MVP Tasks 1–8 收口时的历史树已完成 Debug、Release、Address Sanitizer 与 Thread Sanitizer 全量复跑：四者均为 **958 项测试、107 个套件、零失败**。五进程 Release 性能门、本地 arm64 包和严格 codesign 通过；`build_and_run.sh --verify` 只验证 build、launch 与 `pgrep`。随后另行完成一次有界的手工 `/usr/bin/log show` 观察，证据见 `docs/release/evidence/2026-07-13-openai-advisor-mvp-log-smoke.md`。Tasks 1–8 已分别完成 TDD、专项验证与独立审查并提交。该树早于治理与 Release 契约测试；`v0.1.0` 发布提交的最新全量远端基线是 **967 项测试、108 个套件、零失败**，见本页“GitHub Actions 远端验收”。

- [x] 该历史树 Debug 全量：958 项 / 107 套件 / 零失败。
- [x] 该历史树 Release 全量：958 项 / 107 套件 / 零失败。
- [x] 该历史树 Address Sanitizer：958 项 / 107 套件 / 零失败，无 sanitizer 报告。
- [x] 该历史树 Thread Sanitizer 收口复跑：958 项 / 107 套件 / 零失败，无 race 报告。
- [x] 该历史树五进程 Release 性能门全部通过，数值见“性能基准”。
- [x] `package_release --local` 通过；可执行文件是 Mach-O 64-bit arm64，`lipo` 仅返回 `arm64`，严格 codesign 验证有效并满足 designated requirement。
- [x] `build_and_run.sh --verify` 通过：build、launch、`pgrep` 通过；该脚本不读取或断言日志。
- [x] 2026-07-13 单次手工 `/usr/bin/log show` 时间窗观察到四项固定事件 succeeded，且未观察到 Prism 自有 fault；该结果依赖当时账本/配置，不是可重复脚本门禁。
- [x] 最终独立产品范围审查 READY：27 项测试、3 个套件，零 Critical / Important。
- [x] 最终独立隐私与安全审查 READY：202 项测试、23 个套件，零 Critical / Important。
- [x] 最终独立代码质量审查 READY：60 项测试、5 个套件，零 Critical / Important。

本批没有更新截图证据。用户已同意个人 Beta 先按日志和自动化验证、后续发现 UI 问题再反馈；浅色/深色/提高对比度截图以及完整键盘交互仍是开放的商业发布门禁。VoiceOver 明确不在范围内。三路 READY 只代表本批产品范围、隐私安全和代码质量审查没有 Critical / Important，不代表法律或商业发布验收。当前实现是可日常使用的个人 Beta，不是商业发布完成声明；法律定稿、Developer ID、公证与商业发布验收继续延后。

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

2026-07-12 搜索功能批次当时树的历史证据：以上四个可复现专项命令均为零失败；当时全量 `swift test` 为 749 项测试、87 个套件、零失败。该数值不代表 `v0.1.0` 发布提交；最新全量远端基线见本页“GitHub Actions 远端验收”。用户选择继续暂缓截图，因此本证据不声称已完成视觉验收，也不据此放行商业发布。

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

2026-07-12 资产估值历史批次当时树的历史证据：专项命令为 3 项测试、1 个套件、零失败；当时全量 `swift test` 为 737 项测试、84 个套件、零失败。该数值不代表 `v0.1.0` 发布提交；最新全量远端基线见本页“GitHub Actions 远端验收”。用户选择暂缓截图验证，因此不声称已完成视觉验收，商业发布视觉门仍开放。

## 崩溃面与并发安全门禁

2026-07-12 云端 MVP 实现前的顾问契约树曾在 M4 / 48 GB、arm64 macOS 上完成两次全量动态检查：

```bash
swift test --sanitize=address
swift test --sanitize=thread
```

该历史树的 Address Sanitizer 与 Thread Sanitizer 均为 798 项测试、90 个套件、零失败。2026-07-13 云端顾问 MVP Tasks 1–8 收口时的 958/107 历史树已重新运行两项 sanitizer：ASan 与收口时 TSan 都是 958 项、107 个套件、零失败；ASan 无 sanitizer 报告，TSan 无 race 报告。TSan 收口期间曾在文档中间态触发 3 个架构文档断言，并暴露 1 个加密报告仓库 lock 取消时序失败；文档完成同步且取消时序修复后，该历史树的完整 TSan 复跑通过。中间失败不被记录为通过证据，也没有被忽略。

Sanitizer 结果只证明测试已执行路径没有触发其可检测的问题，不代表不存在逻辑错误，也不能替代长时间运行、低磁盘空间、系统休眠唤醒、真实 owner-only SQLite/文件权限、UI 或签名包验收。新增并发、C API/unsafe 内存或持久化边界后必须重新运行对应 sanitizer。

## 双层本地诊断门禁

| 类别 | 要求 |
| --- | --- |
| Current Mac only | `diagnostics.enc` 位于构建隔离的 Application Support 根目录；专用密钥位于同根目录 owner-only 的主 SQLite 数据库，Prism 运行时不使用 Keychain |
| Data minimization | 只接受固定事件、结果、失败分类、时间和版本；不接受金额、持仓、标的、账户、路径、自由文本或原始错误 |
| Confidentiality/integrity | ChaChaPoly、认证版本头、256 KiB 上限、owner-only 权限、跨实例 CAS 与原子替换；错误密钥、篡改和截断 fail closed。因密钥与密文同处一个 Application Support 数据空间，认证加密只作为完整性/格式保护，不是独立静态数据保密边界 |
| Retention/UI | 最近 100 条；设置页只读，无复制、分享或导出；清除后删除文件并轮换独立密钥 |
| Non-authoritative | 诊断失败不得回滚、重试或改变财务操作；界面明确显示记录不完整 |
| Isolation | `.prismbackup`、完整 JSON/CSV 和单份报告 Markdown 不含诊断；完整删除覆盖诊断文件及主数据库中的诊断密钥记录 |

2026-07-12 的 798/90 结果属于云端 MVP 实现前的历史树。2026-07-13 云端顾问 MVP Tasks 1–8 收口时历史树的 Debug、Release、ASan、TSan 均为 958/107 零失败，性能、本地 arm64 包/签名，以及 `--verify` 的 build/launch/`pgrep` 已复跑通过；该树早于治理与 Release 契约测试，`v0.1.0` 发布提交的 967/108 最新全量远端基线见本页“GitHub Actions 远端验收”。日志结果来自另一次配置相关的手工观察，不是脚本门禁。用户同意个人 Beta 暂缓截图并按日志验收；这些自动化和单次观察证据仍不能替代视觉、Developer ID、公证、法律或商业发布验收。

专项命令：

```bash
swift test --filter 'LocalDiagnosticRecordTests|LocalDiagnosticsKeyProviderTests|EncryptedLocalDiagnosticsRepositoryTests'
swift test --filter 'LocalDiagnosticsControllerTests|LocalDiagnosticsPresentationTests|LocalDiagnosticsIntegrationTests'
```

## CSV 资产快照导入门禁

| 类别 | 要求 |
| --- | --- |
| File boundary | 只接受最大 25 MiB 的普通非符号链接文件；支持 UTF-8 与带 BOM 的 UTF-16 LE/BE，拒绝无效字节和 NUL |
| Mapping | 7 个必填目标字段均需映射，来源列不可复用；可选 `accountName` 只解析唯一的活跃 Account，空值保持为 Unassigned Asset；映射随批次进入加密账本与备份 |
| Validation | 未知、歧义或归档的 `accountName` 逐行报错且不自动创建 Account/Institution；错误行不阻塞有效行；确定重复不可进入提案，可能重复默认不选；单批最多 10,000 项 |
| Atomicity | 应用与撤销各自只允许一个 CAS revision/save；失败、重复和依赖冲突保持账本不变 |
| Privacy | 不保存原始 CSV 或完整路径；只保存文件名、SHA-256、时间、映射和撤销所需的已导入对象 |
| Search | 资产工作区搜索按规范化名称返回活跃 Account、活跃 Institution 和关联 Asset；支持 Account Type 与 Account Purpose，归档容器不进入结果 |

专项命令：

```bash
swift test --filter 'CSVImportTests|ImportBatchTests|AssetImportStoreTests|AssetImportWorkflowTests|AccountImportSearchTests'
./script/run_performance_gates.sh
```

## 本地确定性账户洞察门禁

| 类别 | 要求 |
| --- | --- |
| Facts only | 账户洞察只呈现机构、账户类型、用途、单账户、未归属资产和无活跃机构账户的数量、金额与占比；不得设置集中度风险线，也不得按账户数量判断“过多” |
| Coverage | 金额占比只使用具备最新估值且可换算为报告币种的活跃资产；界面必须分别显示估值缺口与汇率缺口，归档资产、账户和机构不进入活跃统计 |
| Distribution | 分布必须包含活跃账户、机构、类型、用途、空账户和未归属资产；相同账本内容不受输入数组顺序影响，500 个账户容量边界仍保持确定性 |
| Cash target | 现金仅指 `cash` 类资产，并换算为 Account Base Currency；只有用户显式设置 Target Cash Ceiling 且现金估值与汇率证据完整时，才能显示未超过或超出目标的事实 |
| No judgment | 未设置目标、缺少现金估值或缺少现金汇率时不得生成 Cash Above Target 判断；洞察不调用云端模型，也不修改账本 |

专项命令：

```bash
swift test --filter AccountInsightsEngineTests
swift test --filter AdvisorAccountEvidenceTests
PRISM_ASSERT_PERFORMANCE=1 swift test -c release --filter AccountTransferBenchmarkTests
```

2026-07-14 在 arm64 macOS Release 下使用上述有效门禁变量复跑：100 Institutions、500 Accounts、10,000 Transfers，包含顾问 Account 证据构建与完整请求体生成，总链路 `920.713 ms`，顾问请求体 `8,763 bytes`，低于 5 秒与 64 KiB 门限。

## 不可变现金转账门禁

| 类别 | 要求 |
| --- | --- |
| Domain | Transfer 只保存稳定 ID、Financial Date、来源/目标 Account ID、Sent/Received Money 与作废状态；来源目标不同、两端金额为正，同币种金额相等，跨币种不推算 |
| Beijing date | 新增 Transfer 只接受固定 `Asia/Shanghai` 的今天或更早日期；系统时区不得改变是否可保存 |
| Atomicity | 新增与作废各使用一次账本 CAS；保存失败、未来日期、归档账户、重复 ID 和容量超限均保持原账本不变 |
| Immutability | 已保存 Transfer 不提供编辑或物理删除；更正只作废原记录并新建，作废记录保留稳定 ID 和全部原始金额事实 |
| Neutrality | Transfer 不绑定 Asset，不修改 Valuation；有效记录只进入账户间流向，作废记录完全排除，二者都不进入收入、支出、外部现金流、收益或净资产归因 |
| History | Transfer History 按日期、来源与目标筛选；归档 Account 仍可解析旧记录；作废记录计入 10,000 条容量且绝不自动淘汰 |
| Performance | 正式 Release 门以 100 个 Institution、500 个 Account、10,000 条 Transfer 验证账本、历史筛选、JSON/CSV 导出与加密备份往返，要求在 5 秒内完成 |

专项命令：

```bash
swift test --filter 'TransferTests|TransferStoreTests|AccountLifecycleStoreTests'
```

## Account 数据所有权链路门禁

| 类别 | 要求 |
| --- | --- |
| Ledger | Institution、Account 全属性、Asset 归属、Account 洞察策略及有效/作废 Transfer 必须由 `LedgerSnapshot` 精确保留，并随加密 SQLite 账本持久化 |
| Backup / restore | `.prismbackup` 加密往返必须保留全部 Account 领域数据；恢复预览分别显示活跃/归档机构与账户、已归属/未归属资产、有效/作废 Transfer；确认后以现有单次 CAS 整体替换，不自动合并 |
| Readable JSON | 版本化完整 JSON 必须解码回完全相等的 `LedgerSnapshot`，不得遗漏 Account 策略、归属或作废历史 |
| Readable CSV | CSV 必须提供独立 Institution、Account、Asset 和 Transfer 行；Account 暴露主币种、用途、可访问性与 Target Cash Ceiling，Asset 暴露 Account ID，Transfer 分别暴露双端币种/金额与作废状态，同时保留 `completeSnapshot` |
| Complete deletion | 彻底删除清除 Prism 管理存储目录及 Account 领域数据；目录外由用户主动保存的备份、JSON、CSV、Markdown 与 HTML 文件不得删除 |
| Capacity | 100 Institution、500 Account、10,000 Transfer 在新增、解码、备份恢复与导出入口保持同一硬上限；满额拒绝且不淘汰，合法最大账本完整通过 |

专项命令：

```bash
swift test --filter 'AccountDataOwnershipCapacityTests|BackupRestorePreviewTests|PrismBackupServiceTests.roundTrip|ReadableLedgerExportTests|CompleteLocalDataDeletionTests.exactStorageScope'
```

## 首次启动门禁

| 类别 | 要求 |
| --- | --- |
| Eligibility | 全新 revision 0 空账本显示引导；已有非空账本严格迁移完成状态且不被打断 |
| Privacy ordering | 外部行情和资讯运行时只能在引导完成后准备；引导明确本地账本与有限外部数据边界 |
| Atomic ledger setup | 报告币种与五维风险画像在一个 CAS revision/save 中提交；保存失败不得标记引导完成 |
| Risk identity | 承受能力、意愿、期限、流动性需求和最大回撤全部进入带问卷版本及生效时间的 `RiskProfileVersion` |
| Facts-only intelligence | 资讯刷新只保存与展示确定性事实；旧 narrative 字段仅为历史密文解码兼容，新编码必须省略 |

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
| Scope | 包含完整账本、Institution/Account/Asset 归属/Transfer、汇率、分析输入、导入审计、周期报告、行动计划和完整顾问报告历史；不包含缓存、本地诊断、Provider API Key、顾问自动化状态、资讯仓库或应用偏好 |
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
| Complete JSON | 版本化 envelope、排序键、毫秒级 ISO 8601 时间；解码后必须与完整 `LedgerSnapshot` 和顾问报告历史相等 |
| Complete CSV | Institution、Account、Asset、全部估值、Transfer 和负债为表格行；`completeSnapshot.detailsJSON` 必须精确还原财务账本；顾问报告历史不进入 CSV |
| Valuation evidence | JSON 解码及 CSV `completeSnapshot.detailsJSON` 解码后，估值方式、来源和备注必须精确保留 |
| Spreadsheet safety | RFC 4180、UTF-8、CRLF；`= + - @` 及前导空白变体不得成为电子表格公式 |
| Privacy | 只接受受信账本和已验证顾问历史输入；不得包含缓存、本地诊断、API Key、顾问自动化状态、偏好或完整本地路径 |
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

2026-07-12 估值证据批次当时树的历史证据：备份与可读导出联合专项为 10 项测试、2 个套件、零失败；当时全量 `swift test` 为 762 项测试、87 个套件、零失败。该数值不代表 `v0.1.0` 发布提交；最新全量远端基线见本页“GitHub Actions 远端验收”。截图验收仍暂缓，因此本证据不声称视觉验收完成，也不据此放行商业发布。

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
| Cache | 行情缓存与财务账本分离为独立认证加密文件，专用密钥存入主 SQLite 数据库；损坏、错误密钥、大小上限、CAS 失败和原子替换均不破坏账本，但不宣称独立静态数据保密 |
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
swift test --filter 'IntelligenceSettingsTests|OfficialNewsSourcesTests|RSSAtomNewsProviderTests|SecureFeedURLPolicyTests|EncryptedIntelligenceRepositoryTests|DistributionArchitectureTests|HoldingsIntelligenceServiceTests|IntelligencePresentationTests'
```

2026-07-12 此前官方资讯边界当时树将设置、审核目录、RSS/Atom、SSRF/DNS、加密情报仓库、当时存在的 loopback-only Ollama、arm64 分发和刷新服务合并为一个专项命令执行；47 项测试、8 个套件、零失败。该专项数值只保留为历史证据；Ollama 生产路径和测试已在当前树删除，资讯现在只生成确定性事实简报。覆盖的官方来源 allowlist、缓存对账和 DNS/HTTP 前拒绝边界仍由当前回归测试保护。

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
| Privacy | 构建隔离的 Application Support 目录、主 SQLite 数据库和数据文件均为 owner-only，无明文 sidecar；应用运行时不得读取或写入 Keychain |
| Complete deletion | 输入精确短语后停止调度并释放存储；删除构建隔离的完整 Application Support 目录、Prism 偏好域及 Prism 通知/登录项；原 Keychain 中的密钥、Provider 凭据与 epoch 已全部成为主数据库记录，因此不再有运行时 Keychain 清理步骤；外部导出不受影响，部分失败必须可见且可重试 |
| Product scope | 不得生成银行/券商直连、自动交易、具体证券推荐、税务申报或家庭多成员能力 |

## 性能基准

Phase B 固定负载：

- 10,000 笔规范化交易，覆盖买入、卖出和费用。
- 5,000 条估值，验证分析日最新估值选择和整体报告生成。
- 在 Apple Silicon Release 构建下记录墙钟延迟和进程峰值常驻内存。

基准结果必须记录测试日期、硬件、Swift 版本、命令、中位延迟、最慢延迟和峰值内存，不只保留“通过”结论。当前基线将在下方表格中写入：

正式性能门只有一个入口：`./script/run_performance_gates.sh`。脚本在内部固定设置 `PRISM_ASSERT_PERFORMANCE=1`，并用七个独立 Release 测试进程依次运行 Phase B、Phase C、资产导入、加密备份、Phase D、Account/Transfer，以及 5,000 份顾问报告历史分页/搜索基准；任一进程失败时脚本立即失败。不要用普通 `swift test` 结果代替该脚本。普通全量测试仍执行最大负载的功能正确性断言并打印观测值，但不使用会被其他并行套件污染的墙钟或进程生命周期 `ru_maxrss` 判定发布失败。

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
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 云端 MVP 前历史树；10k 交易（买/卖/费用）+ 5k 估值，Release，5 次 | 中位 22.388 ms；最慢 23.434 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 云端 MVP 前历史树；1k 映射持仓提案 + 10k 加密行情缓存，Release，5 次 | 应用刷新中位 20.235 ms、最慢 20.989 ms；加密缓存中位 335.295 ms、最慢 337.550 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 云端 MVP 前历史树；600k PBKDF2-HMAC-SHA256 + ChaChaPoly 账本备份往返，Release | seal 88.708 ms；open 87.882 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 云端 MVP 前历史树；10k CSV 资产行解析、指纹、提案与单次内存 CAS 应用，Release | 预览 2,217.174 ms；应用 12.578 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-12 | M4 / 48 GB, macOS 26.5.2, Swift 6.3.3 | 云端 MVP 前历史树；10k 资讯、50k 关系、365 份简报与五次独立加密缓存往返，Release | 关系中位 1,761.521 ms、最慢 1,778.961 ms；简报中位 93.328 ms、最慢 96.183 ms；加密中位 316.551 ms、最慢 320.528 ms；保存中位 304.642 ms、最慢 308.737 ms；加载中位 11.905 ms、最慢 13.790 ms；冷加载 1,950.940 ms | RSS 中位 113.678 ms、最慢 115.887 ms；独立进程 max RSS 466,583,552 bytes | `./script/run_performance_gates.sh` |
| 2026-07-13 | M4 / 48 GB, arm64 macOS, Swift 6.3.3 | 云端顾问 MVP Tasks 1–8 收口时历史树；10k 交易（买/卖/费用）+ 5k 估值，Release，5 次 | 中位 22.918 ms；最慢 23.724 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-13 | M4 / 48 GB, arm64 macOS, Swift 6.3.3 | 云端顾问 MVP Tasks 1–8 收口时历史树；1k 映射持仓提案 + 10k 加密行情缓存，Release，5 次 | 应用刷新中位 20.006 ms、最慢 20.365 ms；加密缓存中位 341.586 ms、最慢 342.247 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-13 | M4 / 48 GB, arm64 macOS, Swift 6.3.3 | 云端顾问 MVP Tasks 1–8 收口时历史树；600k PBKDF2-HMAC-SHA256 + ChaChaPoly 账本备份往返，Release | seal 90.666 ms；open 92.128 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-13 | M4 / 48 GB, arm64 macOS, Swift 6.3.3 | 云端顾问 MVP Tasks 1–8 收口时历史树；10k CSV 资产行解析、指纹、提案与单次内存 CAS 应用，Release | 预览 2,225.373 ms；应用 12.386 ms | 独立测试进程 | `./script/run_performance_gates.sh` |
| 2026-07-13 | M4 / 48 GB, arm64 macOS, Swift 6.3.3 | 云端顾问 MVP Tasks 1–8 收口时历史树；10k 资讯、50k 关系、365 份简报、500 条 RSS 与五次独立加密缓存往返，Release | 关系中位 1,723.100 ms、最慢 1,737.490 ms；简报中位 77.840 ms、最慢 79.903 ms；加密中位 310.041 ms、最慢 316.330 ms；保存中位 298.071 ms、最慢 303.781 ms；加载中位 11.967 ms、最慢 14.231 ms；冷加载 1,935.607 ms；RSS 中位 114.837 ms、最慢 116.089 ms | 独立进程 max RSS 469,254,144 bytes | `./script/run_performance_gates.sh` |

| 2026-07-14 | M4 / 48 GB, arm64 macOS, Swift 6.3.3 | 100 个 Institution + 500 个 Account + 10,000 条 Transfer；构造账本、顾问 Account 证据与完整请求体、筛选历史、完整 JSON/CSV 导出、生产 600k PBKDF2 加密备份往返，Release | 920.713 ms；顾问请求 8,763 bytes；JSON 5,426,353 bytes；CSV 6,196,675 bytes；备份 4,368,096 bytes | 独立测试进程；本门不设内存阈值 | `PRISM_ASSERT_PERFORMANCE=1 swift test -c release --scratch-path .build-performance-tests --filter AccountTransferBenchmarkTests` |
| 2026-07-14 | M4 / 48 GB, arm64 macOS, Swift 6.3.3 | 5,000 份完整加密顾问报告记录；整库替换、100 条首屏分页与命中全部记录的本地搜索，Release | 整库替换 2,186.873 ms；分页与搜索 426.410 ms | 独立测试进程；门限分别为 5,000 ms 与 1,000 ms | `./script/run_performance_gates.sh` |

内存数据来自已缓存 Release 构建的第二次运行，避免把 Swift 编译器的峰值计入应用基准。首次含编译运行的引擎中位延迟为 22.172 ms，与缓存运行一致。

2026-07-14 Issue #22 收口树通过七门正式脚本：Phase B、Phase C、资产导入、加密备份、Phase D、Account/Transfer 和 5,000 份顾问历史均在独立 Release 进程中通过；新增历史门使用上表实测值。

Phase C 基准同样使用已缓存的 Release 测试包。刷新路径覆盖 Provider 分批、提案验证、AppStore 和加密 SQLite 原子写入；缓存路径覆盖生产 ChaChaPoly 密文、CAS、原子文件替换和解密加载。RSS 是对应独立测试进程的保守上界；`peak footprint` 和测试内部墙钟指标用于比较后续回归，不代表 Provider 网络延迟。

## macOS 运行时验收

2026-07-13 云端顾问 MVP Tasks 1–8 收口时历史树的 `package_release --local` 与 `build_and_run.sh --verify` 均通过。包内可执行文件为 Mach-O 64-bit arm64，`lipo` 仅返回 `arm64`；严格 codesign 验证显示签名有效并满足 designated requirement。该签名是本地 ad-hoc 验证，不是 Developer ID 或 notarized 发行证据。`--verify` 只证明 build、launch 与 `pgrep`，不验证日志或 fault。随后一次手工 `/usr/bin/log show` 在当次启动后的有界窗口观察到 `app_launched`、`ledger_opened`、`market_data_refreshed`、`daily_brief_generated` 为 succeeded，且未观察到 Prism 自有 fault；结果受当时本地账本与配置影响，不是可重复脚本门禁。系统 AppIntents 的 `com.apple.linkd.autoShortcut` Code 4097 是非阻断环境日志，不归因给 Prism。完整脱敏记录见 `docs/release/evidence/2026-07-13-openai-advisor-mvp-log-smoke.md`。截图按用户决定跳过，未形成可复核的完整截图与交互记录，因此下列精确窗口尺寸、明暗/高对比度、Settings 和完整焦点顺序验收仍均不标记完成。

1. 以全新空账本启动，完成三步首次引导；确认不能绕过保存关闭，引导前没有外部运行时启动，完成后币种与风险画像只增加一个 revision。再以已有账本启动，确认不重复显示。
2. 从加密本地账本启动，确认主窗口、侧边栏和工具栏可用。
3. 添加资产与估值，编辑现金流、目标、投入计划、交易历史和配置区间。
4. 验证分析页的可用/不可用状态、图表顺序、不可逆操作确认和保存后修订刷新。
5. 运行市场、外汇、房产、收支和可选浮动利率压力情景，确认净资产、流动性、缺口、缓冲期和偿债率。
6. 退出并重新打开，确认所有输入仍在本地账本中且没有明文财务数据。
7. 在设置中验证 API Key 只进入当前构建 owner-only 的主 SQLite 数据库，Keychain 中不创建 Prism 运行时项目；未确认/过期许可显示未授权，持仓情报逐项显示来源、市场时间、获取时间、延迟和许可。
8. 切换前后台、连续 Cmd-R、保存及撤销 Provider 配置，确认旧请求不会覆盖新配置，行情不可用时所有分析入口显示历史估值提示。
9. 在“设置 → 数据”创建 `.prismbackup`，用错误口令确认失败后以正确口令打开；核对活跃/归档机构与账户、资产归属及有效/作废转账摘要，再确认恢复只增加一个本地 revision 且完整保留 Account 领域数据。取消、错误口令和保存失败均不得改变现有账本。
10. 在资产工作区以标准列与重命名列各导入一个 CSV；分别验证空 `accountName` 保持未归属、唯一活跃账户能归属、未知/歧义/归档账户逐行报错且不会自动创建容器；确认错误行可导出、可能重复默认不选、重复文件被阻止，且无后续依赖的批次可从“导入历史”整批撤销。再按账户名、账户类型、账户用途与机构名搜索，确认 Account、Institution 和关联 Asset 均可发现且归档项不出现。
11. 在“设置 → 数据”分别导出 JSON 与 CSV；确认系统保存面板默认扩展名正确、取消不显示错误、界面明确提示文件未加密，并用文本编辑器或电子表格检查 Institution、Account、Asset 归属、Target Cash Ceiling、Transfer 双端金额与作废状态。彻底删除后确认这些用户主动保存的文件仍存在。
12. 为理财和保险资产录入到期/续期日，建立临近目标、低应急金、越界配置与过期估值；确认提醒中心数量、分组、证据文案和侧边栏徽标同步，短期价格变化不生成交易提示。
13. 在“设置 → 提醒”显式启用通知，确认系统权限只请求一次、通知正文不含名称和金额；修改提醒时间后只保留下一次摘要。再在“设置 → 常规”启用/关闭登录项并核对系统状态。彻底删除应同时清除通知与登录项。
14. 建立类别越界配置，在“分析”确认行动计划；检查计划侧栏选择、任务状态、复盘、策略变更重新确认、归档与空状态。确认复盘明确显示不能归因。
15. 从“财务”菜单和键盘逐项验证 `⌘1`…`⌘8` 与侧栏的总览、资产、分析、情报、计划、报告、提醒、数据质量一致；随后继续 Tab/Shift-Tab 焦点顺序、列表选择和工具栏操作验收。VoiceOver 不属于验收范围。
16. 在资产工作区打开“账户洞察”，切换机构、账户类型、用途和账户维度；确认空账户、未归属资产、无活跃机构账户及估值/汇率缺口如实显示。分别验证未设置现金目标、资料不足、未超过目标和超出目标四种本地事实状态，且界面不出现统一风险线或账户数量判断。
17. 在账户工作区记录同币种和跨币种现金转账，确认跨币种分别填写实际转出/转入金额且保存后资产估值不变；按日期、来源和目标筛选历史，作废一条后确认原始金额仍只读保留、有效流向排除该记录，并确认归档账户名称仍能解析。

若机器锁屏或自动化无法读取窗口，只能记录“构建/启动进程验证通过”，不得把视觉和交互步骤标记完成。

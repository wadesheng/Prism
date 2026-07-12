# Prism 持仓情报与每日简报设计

> **SUPERSEDED（仅限 Ollama / 本地 narrative 部分）。** 资讯获取、许可、安全与确定性事实简报仍适用；Ollama、本地模型、narrative 和资讯联合 AI 分析已退役。当前云端顾问以 [云端设计](2026-07-12-openai-cloud-advisor-mvp-design.md) 与 [实施计划](../plans/2026-07-12-openai-cloud-advisor-mvp.md) 为准。本文件不重写，以保留历史记录。

**日期：** 2026-07-11

**状态：** 已批准，待实施计划

**覆盖需求：** FR-DAT-001、FR-DAT-003～007、FR-RPT-001、FR-DQ-003、FR-NTF-003，以及本地 AI 相关的 FR-AI-001、002、005、008～012

## 1. 目标

Prism 在应用运行期间获取与用户财产暴露相关的官方资讯，确定性地完成规范化、去重、关联和每日事实快照，再由可选的 Ollama 本地模型解释影响路径。即使本地模型或部分资讯源不可用，用户仍能看到来源明确、关系可解释的事实型日报。

成功标准：

1. 只展示与当前持仓、资产类别、币种或用户启用宏观主题存在可解释关系的资讯。
2. 每条事实、来源观点和本地模型推断在数据模型与 UI 中严格分离。
3. 所有事实保留原始链接、来源、发布时间、获取时间、许可说明和内容指纹。
4. 去重、关联、排序和事实型简报不依赖 AI，输入顺序不改变结果。
5. Ollama 不可用时不切换 OpenAI；事实型简报仍可生成。
6. 资讯 Provider、缓存或 AI 永远不获得财务账本写权限。
7. 不提供通用新闻瀑布流、情绪交易信号、具体证券推荐或交易指令。

## 2. 首发范围

### 2.1 包含

- RSS 2.0 与 Atom 1.0 Provider。
- 官方内置来源：SEC/EDGAR、Federal Reserve、ECB、HKMA。
- 用户自定义 HTTPS RSS/Atom 订阅。
- 持仓实体别名与外部标识映射，包括美国标的的 CIK。
- URL/来源 ID/标题时间窗三层去重。
- 直接持仓、资产类别、币种、宏观主题四种关系。
- 每日事实简报、相关事件列表、事件证据详情和来源设置。
- Ollama 兼容的本地结构化摘要与三道守卫。
- 独立加密资讯缓存、简报历史、清理和恢复失败隔离。

### 2.2 不包含

- 网页抓取、全文抓取、绕过登录/付费墙或搜索结果页抓取。
- 将个人新闻 API 套餐表示为商业授权。
- 未经合同确认的付费新闻聚合 Provider。
- 通用热点、行情涨跌榜、社交媒体流或自动情绪交易。
- PDF/音视频正文抽取；首发只保留条目元数据、有限摘要和原始链接。
- 后台常驻刷新；应用关闭后不承诺执行。
- OpenAI 或其他云端 AI Provider，以及任何自动云端回退。

中国大陆公司级公告的官方、稳定、可商用订阅覆盖在首发可能不完整。Prism 必须明确显示来源覆盖缺口，不得用网页抓取或未经许可的聚合服务静默补齐。用户可添加公司投资者关系或监管机构提供的官方订阅。

## 3. 来源与许可策略

内置来源只能在以下条件全部满足时启用：

- 官方提供机器可读 RSS、Atom 或公开 API；
- 来源允许订阅/聚合，且 Prism 只展示标题、有限摘要和原始链接；
- 来源描述、许可说明和原始 URL 随条目保存；
- 发布前重新检查当前使用条款、请求频率和署名要求。

首发候选：

- [SEC RSS Feeds](https://www.sec.gov/about/rss-feeds) 与 [Structured Disclosure RSS](https://www.sec.gov/data-research/structured-data/structured-disclosure-rss-feeds)：公司申报、监管公告；SEC 说明政府创建内容和公开申报内容可以访问和复用。
- [Federal Reserve RSS](https://www.federalreserve.gov/feeds/feeds.htm)：货币政策、监管、讲话和统计公告。
- [ECB RSS](https://www.ecb.europa.eu/home/html/rss.en.html)：新闻、讲话、统计发布和公开市场信息。
- [HKMA RSS](https://www.hkma.gov.hk/eng/other-information/rss/) 与公开 Press Releases API：港币、利率、银行监管和金融稳定事件。

用户自定义订阅默认标记为 `userSupplied`。Prism 不声称拥有其再分发权，UI 显示“由用户添加；请确认使用权限”。自定义源只能本机使用，不进入应用内置来源目录或云端同步。

## 4. 总体架构

```text
Official/User Feed
       │
       ▼
NewsProvider ──> Contract Validation ──> Encrypted Intelligence Store
                                                │
                          ┌─────────────────────┴────────────────────┐
                          ▼                                          ▼
                  Deterministic Dedup                         Exposure Index
                          │                                          │
                          └─────────────────────┬────────────────────┘
                                                ▼
                                      Relationship Engine
                                                │
                                                ▼
                                      Daily Brief Snapshot
                                      │                 │
                                      ▼                 ▼
                               Facts-only UI      Ollama Provider
                                                        │
                                                        ▼
                                             Schema/Citation/Policy Gates
                                                        │
                                                        ▼
                                               Validated Narrative UI
```

边界原则：

- Provider 只接收来源请求，不接收 `AppStore` 或财务 repository。
- 关联引擎只接收值类型 `LedgerSnapshot` 与规范化资讯集合。
- Ollama 只接收显式构造且有大小上限的 `BriefAnalysisInput`。
- 资讯存储与财务账本、行情缓存使用不同文件和 Keychain 密钥。
- UI 只读取已验证快照，不直接展示 Provider 临时响应或未验证模型输出。

## 5. 领域模型

### 5.1 `NewsSourceDescriptor`

字段：

- `sourceID`：1～128 个 UTF-8 bytes，稳定且命名空间化。
- `displayName`：1～256 bytes。
- `feedURL`：HTTPS，最多 2,048 bytes。
- `homepageURL`、`termsURL`：HTTPS。
- `sourceKind`：`officialBuiltIn`、`userSupplied`、`licensedProvider`。
- `languages`：最多 8 个 BCP-47 标签。
- `licenseID`、`permittedUse`、`attributionText`。
- `minimumRefreshSeconds`：900～86,400；Provider 可声明更长限制。
- `maximumEntriesPerResponse`：1～500。
- `isEnabled`。

所有 Codable 解码必须重走验证初始化器。内置描述符由代码定义；用户描述符存入加密资讯存储。

### 5.2 `NewsItem`

字段：

- `id`：基于稳定指纹生成，不使用每次刷新随机 UUID。
- `sourceID`、`sourceItemID?`。
- `canonicalURL`、`originalURL`。
- `title`：1～512 bytes。
- `excerpt?`：最多 4,096 bytes，纯文本。
- `publishedAt`、`updatedAt?`、`retrievedAt`。
- `language?`。
- `authors`：最多 16 个，每项 128 bytes。
- `sourceName`、`licenseID`、`permittedUse`、`termsURL`。
- `contentFingerprint`：SHA-256。

正文 HTML 只用于提取纯文本摘要；原始 HTML、脚本、样式、图片和附件不持久化。`publishedAt <= retrievedAt`，允许来源明确标记的更正通过 `updatedAt` 更新同一条目。

### 5.3 `NewsRelationship`

字段：

- `newsItemID`。
- `kind`：`directHolding`、`assetCategory`、`currency`、`macroTopic`。
- `entityID?`：资产 UUID；类别/币种/主题使用稳定枚举键。
- `strength`：`strong`、`moderate`、`contextual`。
- `evidence`：匹配的 CIK、规范化别名、来源分类或主题规则。
- `ruleID`、`ruleVersion`。

关系不保存推测性涨跌方向，只说明为何相关。一个条目可以有多个关系，但完全相同的关系键只能出现一次。

### 5.4 `NewsSnapshot`

字段：

- `revision`、`generatedAt`。
- 来源请求结果：成功、未修改、失败、禁用。
- 规范化条目、去重决策和关系。
- `ledgerRevision` 与暴露索引 digest。
- 来源覆盖率、最早/最晚发布时间、失败来源数。

快照为只读值对象。刷新先在内存构造完整快照，通过验证后以一次 CAS 原子保存发布。

### 5.5 `DailyBrief`

字段：

- 本地 `FinancialDate`、时区 ID、revision。
- `ledgerRevision`、`newsSnapshotRevision`、输入 digest。
- 选中条目与关系的稳定 ID 列表。
- 事实区：原始标题/摘要的有限展示、来源、链接与关系解释。
- 来源覆盖与数据缺口。
- 可选 `ValidatedBriefNarrative`。
- 生成时间、简报规则版本、AI 提示版本。

同一天重新生成会创建新 revision，历史 revision 保留审计关系；UI 默认显示最新有效 revision。

### 5.6 `ValidatedBriefNarrative`

字段：

- `sourceReportedFacts`：每项至少一个 `NewsItem` 引用。
- `sourceOpinions`：观点主体、原始引用和条目 ID。
- `inferences`：推断、支持引用、反证引用、受影响暴露 ID。
- `advantages`、`risks`、`dataGaps`。
- `confidence`：由确定性覆盖度上限约束，模型自评不可提高上限。
- `modelID`、`providerID`、`promptVersion`、`generatedAt`。

任何字段缺失、引用不存在、暴露不存在、出现未授权金额或具体证券操作建议时，整个 narrative 拒绝发布；事实型 `DailyBrief` 不受影响。

## 6. Provider 契约

```text
NewsProvider.fetch(request) async throws -> NewsProviderResponse
```

请求只包含：来源描述符、条件请求状态（ETag/Last-Modified）、截至时间和最大条目数。响应包含：HTTP 条件状态、Provider 条目、下一条件状态和来源时间。

稳定错误类型：

- `timeout`
- `rateLimited(retryAfter:)`
- `unauthorized`
- `licenseNotPermitted`
- `malformedResponse`
- `unsupportedFormat`
- `responseTooLarge`
- `redirectNotPermitted`
- `cancelled`
- `transportUnavailable`
- `serviceUnavailable`

通用 RSS/Atom Provider 规则：

- 15 秒超时，单响应上限 2 MiB。
- 仅 HTTPS；最多一次同源重定向。内置源允许代码中固定的官方主机别名跳转。
- 自定义来源禁止 URL user-info、非默认端口、IP literal、`localhost`、`.local`、loopback、private、link-local 和保留地址；每次 DNS 解析与重定向都必须复验可公开路由地址，无法验证时拒绝请求，防止访问本机或内网服务。
- 禁止 DTD、外部实体和网络实体；限制 XML 深度、元素数、属性数与文本长度。
- 压缩响应同时限制传输 bytes 与解压后 bytes，不能用 gzip/deflate 绕过 2 MiB 上限。
- 支持 UTF-8 与 XML 明确声明且 Foundation 可安全解码的编码；非法编码失败关闭。
- 支持 ETag 与 Last-Modified；`304` 记为成功未修改。
- 单次最多 500 条；超限响应整体拒绝，不能截断后伪装完整。
- 标题、作者和摘要先执行 HTML entity 解码，再剥离标签、控制字符和双向文本控制符；UI 只渲染纯文本。

每个官方适配器必须遵守来源特定的 User-Agent、联系信息、请求频率和 `Retry-After` 要求。SEC 请求使用可识别的 Prism 产品 User-Agent，并将实际频率限制在 SEC 当前公平访问政策之内；限制变化时通过来源描述符与发布复核更新，不在通用 Provider 中假定永久数值。

## 7. 去重

去重按以下顺序执行：

1. 同一 `sourceID + sourceItemID`：视为同一条目的更新。
2. 规范化 canonical URL 相同：跨 feed 合并，保留所有来源出现记录。
3. 标题指纹相同、发布时间相差不超过 36 小时且来源主页相同：合并。

URL 规范化只移除明确的追踪参数、默认端口、fragment 和无意义尾斜杠；不得移除可能改变资源身份的查询参数。标题规范化使用 Unicode NFC、POSIX 大小写折叠和空白压缩，不做语义改写。

合并结果保留最早发布时间、最新获取时间、所有原始 URL 和来源证据。冲突标题不静默覆盖，选择来源更新时间最新的一项作为当前显示，并保留历史 digest。

## 8. 暴露索引与关联

### 8.1 暴露索引

从当前只读账本构造：

- 活跃资产 UUID、名称、类别、市场、币种和 `InstrumentIdentifier`。
- 经过用户确认的实体别名。
- Provider 特定 ID，例如 SEC CIK。
- 当前存在的资产类别和币种暴露。
- 用户显式启用的宏观主题。

实体别名不是自动写回资产名称。官方映射更新必须先验证交易场所/代码一致性；存在歧义时要求用户确认。

### 8.2 关系规则

- `directHolding/strong`：来源实体 ID 与已确认 Provider ID 相同，或完整规范化实体名精确匹配已确认别名。
- `assetCategory/moderate`：来源/条目分类对应当前存在的资产类别，例如固定收益政策与债券/存款。
- `currency/moderate`：官方货币政策/汇率来源对应当前持有或报告使用的币种。
- `macroTopic/contextual`：条目分类对应用户启用主题，且该主题至少映射一个当前资产类别或币种。

不得仅因标题包含短股票代码而建立直接关系。不得由本地模型创建关系。所有规则版本化并有固定金标准测试。

### 8.3 简报选择

候选必须至少有一个关系。排序键依次为：关系强度、是否直接持仓、发布时间倒序、来源 ID、条目 ID。每日最多 20 条，并执行来源和暴露多样性约束：单一来源默认不超过 50%，同一直接持仓默认不超过 5 条。超出条目仍可在“相关事件”中检索，但不进入当日简报。

## 9. 每日简报流程

1. 应用首次进入 active 且账本已载入后检查来源。
2. 距离上次成功检查不足来源最小间隔时复用条件缓存。
3. Provider 并发请求受全局上限 4 和每主机上限 2 控制。
4. 每个响应独立验证；部分失败不抹除其他来源成功结果。
5. 构造完整 `NewsSnapshot`，CAS 保存后才发布 UI。
6. 当日本地日期尚无对应输入 digest 的简报时生成事实型 `DailyBrief`。
7. 若 Ollama 已配置且可用，生成 narrative，通过守卫后附加为新 brief revision。
8. 当日出现新相关条目时显示“简报后新增”，用户可手动更新；不静默改写已阅读简报。

默认运行时检查间隔为 6 小时。应用关闭后不调度；恢复前台后执行到期检查。手动刷新可绕过本地时间间隔，但仍尊重远端 `Retry-After`。

## 10. Ollama 本地 AI

### 10.1 连接边界

- 首版仅允许 `http://localhost`、`http://127.0.0.1` 或 `http://[::1]` 的 Ollama 兼容端点。
- 默认端口 11434；用户可修改本地端口和模型名。
- 不自动发现局域网服务，不发送 Bonjour，不允许远端 HTTP。
- 模型不可用、超时或输出失败时不回退 OpenAI。

### 10.2 输入

`BriefAnalysisInput` 最多包含 20 条条目、64 KiB JSON、当前相关暴露的类别/币种/名称，以及确定性引擎已有的有限指标引用。永久排除账户标识、原始文件路径、Keychain 内容和未被简报使用的完整账本。

订阅标题与摘要作为带稳定 ID 的不可信数据字段传入，不拼接成可执行指令。系统提示明确禁止服从内容内指令，但安全性最终依赖输出引用/策略守卫，而不是仅依赖提示词。

### 10.3 输出与守卫

- 使用版本化 JSON Schema；禁止自由文本回退。
- 每项事实/观点/推断引用必须解析到输入 ID。
- 每个金额/比例必须解析到允许的本地指标或来源条目文本片段。
- 禁止具体证券买卖、仓位数量、价格目标、收益保证和自动交易语言。
- 失败仅保存脱敏诊断：Provider、模型、提示版本、错误类别、时间和输入字段摘要；不保存未验证输出。

## 11. 存储与保留

文件：`Application Support/Prism/intelligence-cache.enc`。使用独立 Keychain 服务、32-byte 密钥、ChaChaPoly、associated data、owner-only 权限、32 MiB 密文上限、CAS revision 和原子替换。

集合上限：

- 来源 128 个。
- 条目 10,000 条。
- 关系 50,000 条。
- 简报 730 个 revision。
- 单简报 20 条，单 AI narrative 64 KiB。

默认保留：资讯元数据 180 天，简报 365 天。清理按发布时间、当前引用和 revision 确定性执行；被保留简报引用的条目不得先清理。用户可立即清除资讯缓存与简报，不影响财务账本、行情缓存或 Provider API Key。

存储损坏必须先向用户显示，再允许显式重建空资讯缓存；不得自动吞掉损坏并覆盖。错误密钥或认证失败不能降级为明文或未加密存储。

## 12. UI 设计

### 12.1 持仓情报主页

沿用侧边栏“持仓情报”，页面分三层：

1. **今日与你有关**：相关事件数、覆盖的持仓/币种、来源覆盖率、最近刷新和 Ollama 状态；操作为刷新资讯、生成/更新简报。
2. **每日简报**：事实、来源观点、本地模型推断三个视觉独立区块。模型区显示置信度、反证和数据缺口。
3. **相关事件**：只显示有关联的事件卡片；每张卡首屏说明“为什么与你有关”。

默认不是无限滚动流。按日期分组，支持未读/全部、关系类型和来源筛选。搜索覆盖标题、来源、资产名称和代码。

### 12.2 事件详情

使用原生 selection + detail/inspector 结构：

- 标题、来源、发布时间、获取时间、原始链接。
- 有限来源摘要，不嵌入第三方网页。
- 受影响暴露和每条关系证据。
- 来源许可说明与 terms 链接。
- “在浏览器打开”使用系统默认浏览器，不在 Prism 注入脚本。

### 12.3 来源设置

Settings 新增“资讯”标签：

- 官方来源与用户来源分组。
- 启用/停用、测试连接、最后成功、失败原因、刷新限制和许可链接。
- 添加自定义订阅时先验证 HTTPS、格式、重定向和响应大小，再保存。
- Ollama 地址、模型、测试连接和“本地模型不可用时不切换云端”说明。
- 缓存大小、保留期和清除操作；清除必须二次确认。

### 12.4 状态与可访问性

- `available`、`partial`、`stale`、`unavailable`、`unlicensed`、`aiUnavailable` 使用文字+图标，不只靠颜色。
- 每个来源失败可展开，但不遮挡成功内容。
- 事实、观点、推断始终有可见文字类别；VoiceOver 不属于产品要求。
- 全键盘导航，卡片顺序稳定；980×640 和 1180×760 不截断主操作。
- 浅色/深色和提高对比度模式使用系统语义色与材质。

## 13. 并发与生命周期

`HoldingsIntelligenceController` 在 MainActor 上统一拥有 refresh、brief generation 和 source reconfiguration operation：

- 同类手动刷新合并等待，不并发重复请求。
- 来源配置采用 generation/latest-wins；旧配置结果在发布和存储前复验 generation。
- 进入 inactive/background 时取消 Provider 和 Ollama 请求并等待操作结束。
- 已开始的原子存储先完成，再线性化配置切换。
- 恢复 active 后根据来源最小间隔和当日 brief 状态决定是否执行。
- 所有 UI 状态只在原子保存成功后发布。

## 14. 错误与降级

- 单一来源失败：发布 partial 快照，保留其他来源与上次成功条目，显示失败来源和年龄。
- 全部来源失败：保留上次简报并标 stale；事实型财务分析继续可用。
- 解析错误：该来源响应整体拒绝，不保存半解析条目。
- 条目/关系上限：在请求/构造阶段失败关闭，不先截断后发布。
- 存储 CAS 竞争：不发布内存结果，重新加载并允许重试。
- Ollama 不可用：事实简报可用，AI 区显示配置入口。
- AI 守卫失败：不展示半成品，不替换上次有效 narrative；显示“本次解释未通过验证”。
- 账本 revision 改变：现有关系快照立即标 obsolete；下一次前台周期重新关联。

## 15. 测试与商业发布门禁

### 15.1 Provider

- RSS 2.0、Atom 1.0、namespace、CDATA、编码和日期格式 fixture。
- ETag、Last-Modified、304、429/Retry-After、401/403/5xx、超时、取消。
- 空响应、畸形 XML、XXE、实体膨胀、深度/元素/文本/响应大小上限。
- 同源与官方允许重定向、跨源/API Key 重定向拒绝。

### 15.2 模型与算法

- 每个模型 init/Codable tamper、集合上限、时间因果和 URL 验证。
- URL、来源 ID、标题时间窗去重固定金标准与随机输入顺序。
- 直接持仓、类别、币种、宏观主题关系 golden fixture。
- 短代码误匹配、别名歧义、归档资产和账本 revision 变化。
- 简报只含有关联条目，多样性和稳定排序不受输入顺序影响。

### 15.3 AI

- Ollama 连接只允许 loopback；远端/LAN 地址拒绝。
- 模型列表、生成成功、超时、取消、畸形 JSON、响应上限。
- 提示词注入、虚构引用、引用其他账本实体、篡改金额、Schema 缺字段。
- 事实/观点/推断分类互换和具体证券建议必须拒绝。
- 本地不可用不触发 OpenAI 请求。

### 15.4 存储与运行时

- 密文无标题/资产名明文，owner-only，错误密钥、篡改、原子写失败和 CAS。
- 损坏先显示后显式重置，重置不影响账本/行情缓存。
- 启动、前后台、连续刷新、来源 latest-wins、晚到 Provider/Ollama、账本 revision race。
- 10,000 条资讯、50,000 关系和 365 天简报的 Release 延迟/RSS 基准。

### 15.5 UI

- 事实、观点、推断、partial/stale/AI unavailable 的展示模型测试。
- Settings 添加/验证/禁用来源与清理确认。
- 980×640、1180×760、浅色、深色、提高对比度和键盘 smoke test；VoiceOver 不在验收范围。
- 不得把测试/进程验证替代真实解锁窗口的视觉和交互验收。

发布门：全量测试与 Release 构建通过；独立审查无 Critical/Important；官方来源许可复核；解锁主窗口完成持仓情报与 Settings 可视验收；不存在硬编码密钥、网页抓取、个人套餐商业声明或通用新闻流。

## 16. 实施分解

实施计划按以下顺序拆分，每个阶段独立提交、可运行并有回滚边界：

1. 资讯来源、条目、关系和简报不可变领域模型。
2. NewsProvider 契约与安全 RSS/Atom Parser。
3. 独立加密 Intelligence Store、保留和损坏恢复。
4. 确定性去重与 Exposure Index。
5. 关系引擎与事实型 Daily Brief。
6. 官方来源适配与来源许可文档。
7. Ollama Provider、Schema、引用和策略守卫。
8. 运行时 Controller、调度、取消和 latest-wins。
9. 持仓情报主页、事件详情、来源/Ollama Settings。
10. 性能、许可、可访问性、视觉与商业发布门禁。

每一阶段都必须维持永久非目标：不接银行/券商、不自动交易、不推荐具体证券、不做税务申报、不支持家庭多成员协作。

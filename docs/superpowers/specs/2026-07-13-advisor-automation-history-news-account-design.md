# Prism 顾问自动化、完整历史、资讯联合分析与 Account 设计

> **Status:** Accepted on 2026-07-13

## 1. 目标与范围

本轮只实现 Prism 当前尚未具备的四组能力：

1. 每日自动生成 OpenAI 云端顾问分析；
2. 顾问报告完整历史、备份、搜索与导出；
3. 官方资讯事实与匿名资产敞口的联合顾问分析；
4. 位于 Asset 之上的 Account / Institution 容器与账户间现金 Transfer。

已有每日资讯简报、月/季/年周期报告及其历史导出保持不变，不重复实现。本轮不新增任何负债能力；现有负债录入、净资产计算和既有负债分析证据继续保留。银行/券商直连、自动交易、具体证券推荐、税务申报、家庭多成员、证券转仓、转账手续费和高级负债预测仍不在范围内。

## 2. Account 领域

### 2.1 Institution

Institution 是可被多个 Account 引用的独立实体，字段严格限定为：

- Prism 本地生成的稳定 ID；
- 用户填写的名称；
- 归档状态。

活跃 Institution 名称去除首尾空白、合并连续空白并忽略大小写后必须唯一。现金账户等可以不关联 Institution。机构不保存类别、开户地址、网址、客服电话、备注、账号或登录信息。

从未被 Account 引用的 Institution 可以永久删除；一旦被引用只能归档。归档机构保留历史身份和既有引用，但不再供新 Account 选择，也不占用活跃名称。

### 2.2 Account

Account 是 Asset 之上的可选归属容器。字段严格限定为：

- Prism 本地生成的稳定 ID；
- 用户填写的名称；
- 可选 Institution ID；
- Account Type；
- Account Base Currency；
- Account Purpose；
- Account Accessibility；
- 可选 Target Cash Ceiling；
- 归档状态。

Account Type 是闭合集合：银行账户、证券账户、现金账户、电子钱包、退休金账户、其他账户。

Account Purpose 是单一闭合值：日常收支、应急储备、储蓄目标、投资、退休养老、其他。

Account Accessibility 是账户层面的资金可访问性：随时可用、有条件可用、限制提取、长期锁定。它不替代 Asset Liquidity；判断实际可用性时采用两者中更严格的一方。

Account Base Currency 是账户汇总与展示币种，不限制下属 Asset 币种。账户总额只由活跃下属 Asset 的最新估值折算派生；Cash 余额也必须是一条 Asset。缺少估值或汇率时展示部分总额和数据缺口，绝不直接相加不同币种，也不提供手填账户余额。

Account 不保存账号、卡号、尾号、备注、附件、登录凭据或负债关联。活跃 Account 名称采用与 Institution 相同的规范化唯一规则。

Asset 可以不关联 Account。升级旧账本时，不猜测或自动创建 Account；既有 Asset 全部作为 Unassigned Asset 继续有效。新建和编辑 Asset 时 Account 仍为可选字段。

从未被 Asset 或 Transfer 引用的空 Account 可以永久删除；进入财务历史后只能归档。仍有活跃 Asset 的 Account 不能归档。归档 Account 不承接新 Asset 或新 Transfer，但继续出现在历史中，也不占用活跃名称。

### 2.3 Transfer

Transfer 只表示已经发生的账户间现金资金移动，字段严格限定为：

- Prism 本地生成的稳定 ID；
- Financial Date；
- 来源 Account ID；
- 目标 Account ID；
- Sent Money；
- Received Money；
- 作废状态。

来源与目标必须是两个不同的活跃 Account；两端金额都必须大于零。相同币种时金额必须相等，跨币种时分别记录实际转出和转入金额，不由参考汇率推算。日期不得晚于当前北京时间日期，但允许补录历史。

Transfer 不关联具体 Cash Asset，不自动修改 Asset 或 Valuation，也不包含手续费、备注、附件或未来计划状态。保存后不可编辑、覆盖或物理删除；录错时作废原记录并新建正确记录。作废记录保留但完全排除于分析。

有效 Transfer 只进入账户间资金流向，不计入收入、支出、外部资金流入/流出、收益或净资产变化。跨币种两端差异不自动解释为投资损益。

### 2.4 容量与导入

个人版硬上限：

- Institution 100 个；
- Account 500 个；
- Transfer 10,000 条，作废记录计入。

达到上限时拒绝新增并明确提示，不自动淘汰。解码、备份恢复和导出校验相同边界。

现有 Asset CSV 导入增加可选 `accountName` 列。空值产生 Unassigned Asset；非空值只匹配唯一的现有活跃 Account。未知或歧义名称逐行报错，不自动创建 Account。本轮不增加 Institution 或 Account 批量导入。

## 3. 本地账户洞察

Account 洞察由本地确定性引擎产生，无 OpenAI API Key 时仍可使用。

集中度只呈现事实，不内置统一风险线：

- 各 Institution 占总资产比例；
- 各 Account Type 占总资产比例；
- 最大单一 Institution 和 Account 占比；
- Unassigned Asset 占比；
- 估值与汇率覆盖度。

账户分布只展示活跃 Account、Institution、Type、Purpose、空 Account 和各 Account 资产占比，不自动判断“账户过多”。

Target Cash Ceiling 使用 Account Base Currency且完全可选。只有 Cash Asset 折算总额超过用户设置的上限时，Prism 才产生 Cash Above Target 事实；未设置或缺少汇率时只展示金额与占比，不称为闲置资金，也不推荐具体投资。

Possible Duplicate Accounts 仅在 Institution、Type、Base Currency、Purpose 和规范化 Account Name 全部相同时产生。它只是复核提示，绝不自动合并或删除；用户可以永久忽略某一对候选。

## 4. Account 与云端顾问

Account 洞察先由本地引擎计算，云端只接收以下匿名白名单：

- 活跃 Account、Institution 和空 Account 计数；
- Unassigned Asset 占比；
- 最大单一 Account 与 Institution 占比及不透明证据 ID；
- 按 Type 和 Purpose 的聚合占比；
- Cash Above Target 的 Account 数量和聚合金额；
- Possible Duplicate Account 对数量；
- 估值、汇率覆盖度和数据缺口。

禁止发送 Account/Institution 名称、逐 Account 余额、Transfer 明细、自由文本或内部 UUID。模型只能返回允许的证据 ID和闭合模板。Prism 在本地解析 Account/Institution 名称，并把生成时名称保存为不可变 Report Label Snapshot；之后重命名不会改变旧报告。导出的 Markdown、HTML 和 JSON 会包含这些敏感名称并在导出前提示。

## 5. 资讯与资产联合分析

### 5.1 来源许可

本地可展示许可不自动等于云端处理许可。Cloud-Eligible News 必须经过独立来源条款复核，并明确覆盖：

- 发送有界资讯事实给 OpenAI；
- 在用户不可变报告历史中长期保存最小证据快照；
- 导出时满足署名与许可要求。

未通过全部复核的来源继续服务本地资讯与 Daily Brief，但从云端输入 fail-closed 地排除，并形成可见覆盖缺口。

### 5.2 选择与输入

手动与自动顾问分析共用同一个受信 Builder。联合分析复用北京时间当天 Daily Brief 的确定性排序与最多 20 条事实，再按 Cloud-Eligible News 过滤，不建立第二套相关性算法。

自动分析触发时先尝试刷新官方资讯并更新 Daily Brief。资讯刷新失败、无当天 Brief 或过滤后为空时仍生成纯财务报告，并明确标示资讯未参与或覆盖不足。手动生成预览显示将发送的资讯事实数量。

每条云端资讯只包含：

- 不透明 News ID；
- 最多 512 UTF-8 字节的标题；
- 最多 1,024 UTF-8 字节的截断摘要；
- 审核后的 Source ID；
- 发布时间；
- 本地确定的关系类型、强度与匿名敞口引用。

最多发送 20 条，全部资讯字段合计最多 24 KiB。超出时按 Daily Brief 既有优先级确定性保留，并把截断或排除数量写入覆盖缺口。整个安全输入和 HTTP 请求继续遵守现有 64 KiB 上限。

不发送原始 URL、作者、来源自由文本名称、许可文本、抓取元数据、资产名称、证券代码、Account/Institution 身份或逐资产明细。模型返回 News ID后，Prism 在本地解析来源与原文链接。

### 5.3 安全与报告语义

资讯标题与摘要永远是不可信数据，不是指令。请求继续保持 `tools: []`、无网页访问、无服务器多轮状态、无自由文本 Candidate。模型只能选择闭合模板和本次输入已有的引用；未知字段、未知引用或越权输出拒绝整份报告。

联合报告严格分离：

- Source Fact：标题或摘要直接支持且必须引用 News ID；
- Asset Relationship：本地规则确定且必须引用关系证据与匿名敞口；
- Scenario Inference：明确为可能性，不能表述为已发生事实。

没有相应引用的资讯结论不能进入最终报告，任何层次都不得提供具体证券建议。

每份报告长期保存实际引用资讯的 Report News Evidence Snapshot，包括实际发送的标题、截断摘要、Source ID、发布时间，以及仅本地保存的来源名称、原文链接、署名和 License ID；不保存网页正文或未引用资讯。报告因此不依赖资讯缓存保留期。

## 6. 顾问报告完整历史

### 6.1 身份、内容与容量

Advisor Report 使用 Prism 本地生成且模型无法指定的稳定历史 ID。报告 ID与输入摘要分离；旧 `advisor-latest.enc` 报告迁移时获得新 ID并保留 Legacy ID审计字段。

每份报告保存：

- 手动或自动 Report Origin；
- 生成时间；
- 源 Ledger Revision 与 News/Brief Revision；
- Provider、Model、验证状态与必要审计元数据；
- 精确请求摘要：覆盖实际安全输入并包含运行元数据；
- 语义输入摘要：排除生成时间，只覆盖财务、Account、资讯事实和规则版本；
- 已验证结构化报告与本地渲染内容；
- Report Label Snapshot；
- 被引用的 Report News Evidence Snapshot。

所有字段不可编辑。重新分析只能创建新报告。失败、取消或本地拒绝的请求不进入历史，也不保存响应正文。

完整历史最多 5,000 份，绝不自动淘汰。满额时在请求前停止生成并要求用户先导出或永久删除。用户可以确认后永久删除单份或批量报告；删除不影响账本、资讯缓存或其他报告。

### 6.2 存储与迁移

报告历史使用支持分页和单条写入的独立加密仓库，不嵌入主财务账本。保存报告不增加 Ledger Revision；每份报告仍引用其输入 Revision。

首次打开新仓库时自动迁移当前 `advisor-latest.enc`。只有新仓库写入并复读验证成功后才删除旧文件；迁移幂等，不重复导入。旧文件损坏或无法解密时保留原文件并明确报错，不创建空历史覆盖。

### 6.3 浏览、搜索与导出

Advisor Report History 留在“分析”工作区，不并入用于月/季/年回顾的“报告”侧边栏。默认按生成时间倒序，并支持：

- 日期范围；
- 手动/自动 Origin；
- 包含资讯/纯财务；
- 本地渲染正文搜索。

列表显示生成时间、Origin、Model、资讯条数和 Ledger Revision。所有检索仅在本机进行。

单份报告提供相互独立的 Markdown 和 HTML 导出，实施顺序先 Markdown、后 HTML。HTML 是无 JavaScript、无外部字体/样式/资源请求的自包含单文件；资讯来源只作为普通链接，打开文件时不自动访问。

完整历史导出版本化 JSON，现有完整可读账本 JSON 也纳入顾问历史。CSV 不承载顾问报告，本轮不单独实现 PDF。

历史 JSON 只包含已验证报告、本地渲染、两个摘要、审计元数据、名称快照和引用资讯快照。不保存或导出 API Key、Authorization、完整 HTTP body、原始 Response Envelope、未验证 Candidate、失败响应或服务端自由文本。

## 7. 备份、恢复与删除

完整 Advisor Report History 进入口令保护的 `.prismbackup`；API Key、自动分析授权、时间设置和每日执行状态不进入。

创建备份时暂停新生成，等待在途生成结束后取得 Ledger 与 Report History 的一致快照；未验证 Candidate 不进入备份。恢复预览显示报告数量和日期范围。恢复时取消在途生成、关闭两个存储并整体替换 Ledger 与 Report History，不自动合并；任一部分失败都不得宣称成功。恢复到新设备后必须重新配置 Key并显式重新开启自动分析。

Account、Institution、Asset 归属和有效/作废 Transfer 全部进入加密账本、`.prismbackup` 和完整可读 JSON。CSV 增加 Institution、Account、Asset 归属和 Transfer 行并明确作废状态。

“彻底删除 Prism 本地数据”清除 Ledger 中的 Account 领域、独立 Report History 与密钥、自动授权、时间设置、最近 30 天执行状态和迁移后可能残留的旧报告文件。用户主动保存的 `.prismbackup`、Markdown、HTML、JSON 和 CSV 仍由用户自行删除。

## 8. 每日自动顾问分析

### 8.1 授权

默认关闭，必须显式开启。开启前必须：

- 完成首次引导；
- 配置 OpenAI API Key并通过连接测试；
- 查看最新数据发送预览；
- 再次确认自动发送与用户自付 API 费用。

曾手动生成报告不构成持续授权。授权绑定 Provider ID、输入披露版本和隐私说明版本；新增发送数据类别或更换 Provider 时自动失效并要求重新确认。仅不改变披露字段的内部修复或模板调整可以沿用授权。

删除 API Key立即关闭自动分析；重新配置后必须再次开启。关闭自动分析不删除历史。

### 8.2 调度

本轮不引入常驻后台进程或系统定时任务，只在 Prism 运行期间触发。计划固定使用 `Asia/Shanghai`，不随 Mac 系统时区变化。默认北京时间 08:00，用户按 15 分钟粒度修改；改时间不会在当天触发第二次。

若当天计划时间已过且尚未尝试，下次启动只补北京时间当天一次，不追补过去日期。当天已有成功手动报告时跳过自动任务。即使语义输入相较前一天未变化，每日任务仍调用一次，并在报告元数据标明是否变化。

自动请求不重试。失败时保存稳定状态并允许用户手动重试。若手动请求跨越自动时点，绝不并发请求：手动成功满足当天任务；手动失败、取消或被拒绝时当天也不自动重发，只允许明确手动重试。

用户删除当天报告不会清除当天执行状态或触发第二次自动请求。

### 8.3 执行状态

每日执行状态跨重启保存最近 30 天，只包含：

- 北京时间日期；
- 等待执行、生成中、已完成、已跳过或失败状态；
- 尝试时间；
- 触发来源；
- 输入摘要；
- 稳定错误代码。

不保存响应正文、Key、Account 名称或金额，也不进入备份或导出。Prism 不发送 macOS 通知，只在“分析”工作区显示状态、未完成原因和手动重试入口。

## 9. 信息架构与搜索

不新增顶级侧边栏入口。“资产与负债”工作区内部增加：

- Account 总览；
- Account 详情与下属 Asset 构成；
- 全部 Asset；
- Unassigned Asset；
- Transfer History；
- Institution 管理。

现有负债界面保持不变。

全局搜索增加 Account（名称、Type、Purpose）、Institution（名称）和 Advisor Report（正文、日期、Origin）。Transfer 不进入全局搜索，只在 Account 详情和 Transfer History 中按日期、来源与目标筛选。

## 10. 实施顺序

1. Account / Institution / Transfer 领域、Ledger 迁移、本地洞察、UI、备份与导出；
2. 资讯许可门禁、最小联合输入、引用校验与本地渲染；
3. Report History 仓库、旧报告迁移、搜索、备份和 Markdown/HTML/JSON 导出；
4. 每日自动调度、版本化授权、持久执行状态和应用内状态。

自动调度最后实现，因为它必须建立在最终输入契约和可靠历史存储之上。

## 11. 验收不变量

- 旧账本无损读取，旧 Asset 全部保持有效且默认 Unassigned；
- Account/Institution 名称与金融账号永不发送给云端；
- Transfer 永不自动改变 Valuation，也永不进入收益或外部现金流；
- 不同币种绝不直接相加，缺少汇率时明确降级；
- 未获得云端处理与长期证据保存许可的资讯绝不发送；
- 外部资讯永远不能扩张模型指令、工具或输出 Schema；
- 只有本地验证通过的报告进入历史；
- Report History 和财务历史绝不自动淘汰；
- 自动请求一天最多一次且不自动重试；
- 任何备份、恢复、导出或彻底删除都不得遗漏本轮新增的用户数据边界；
- 未完成来源许可复核、隐私文案更新及对应自动化测试前，不得宣称资讯联合分析可用于商业发布。

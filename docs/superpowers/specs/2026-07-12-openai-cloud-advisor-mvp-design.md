# Prism OpenAI 云端财务分析 MVP 设计

## 1. 决策与目标

Prism 移除本地 Ollama 与本地模型产品能力，改为云端 API only。首个 Provider 为 OpenAI Responses API，采用用户自备 API Key（BYOK），目标是在 1～2 个工作日内交付可日常使用的最小版本：

- API Key 在当前 Mac 的 Keychain 保存、删除和连接测试；
- 用户手动生成一份脱敏的云端财务分析；
- 本地校验并确定性渲染结构化报告；
- 展示生成、取消、成功、数据变化和基础失败状态；
- 在当前 Mac 加密保存最新一份已验证报告。

本设计取代此前“本地 Ollama 财务顾问 Provider”方向。已完成或正在实现的安全输入、无自由文本 Candidate、版本化模板 Renderer、引用校验和 guarded finalization 属于 Provider 无关安全边界，保留并适配 OpenAI；Ollama 网络、配置、提示与运行编排不保留。

## 2. 首版范围

### 2.1 必须交付

1. OpenAI API Key Keychain 管理。
2. 固定 OpenAI Provider 与受支持模型配置。
3. 手动生成云端财务分析。
4. 严格 Structured Outputs Candidate。
5. 本地引用校验、版本化模板渲染和最终报告展示。
6. 最新一份报告的本机加密保存与恢复。
7. 取消、重试和基础错误呈现。
8. 删除 Ollama 设置、引导、Provider 和生产运行路径。

### 2.2 明确延后

- 每日自动生成与后台调度；
- 完整报告历史、搜索、导出和备份集成；
- Advisor 与官方资讯的联合分析；
- 多云 Provider、OpenAI-compatible 自定义地址和任意模型字符串；
- Account 模型；
- 高级负债偿还、利息和预测；
- Developer ID、notarization、法律与视觉等商业发布最终验收。

银行/券商直连、自动交易、具体证券推荐、税务申报和家庭多成员协作仍是永久排除项。

## 3. 用户授权与隐私边界

云端生成只由用户点击触发，不自动发送。设置页和生成按钮附近必须明确说明：脱敏后的财务聚合数据会发送到 OpenAI，并受用户 OpenAI 账户和 OpenAI 数据政策约束。

API Key：

- 由用户输入并承担其 OpenAI API 账户费用；
- 使用独立、不可同步、当前设备限定的 Data Protection Keychain 服务保存；
- 不进入 `UserDefaults`、账本、报告库、备份、导出、诊断、日志、错误文本或崩溃上下文；
- UI 只显示是否已配置与固定掩码，不回显完整 Key；
- 删除 Key 后立即取消在途生成并清除内存副本。

发送输入继续使用显式 allowlist 的 `AdvisorAnalysisInput`。禁止发送：

- 资产、负债、目标或账户名称；
- 证券代码、ISIN、基金代码或逐资产身份；
- 交易明细、成本批次和单笔金额；
- 账户号、银行卡号、身份证件、登录凭证；
- 估值备注、数据源自由文本、导入文件名或路径；
- UUID、Keychain 信息、诊断记录和本地文件位置。

允许发送的只有报告币种、账本修订、公式版本、类别级配置、匿名目标、确定性聚合指标、压力测试聚合、数据质量代码、提案类别引用、生成时间和客观置信度上限。

OpenAI 请求显式使用 `store: false`，不使用 `previous_response_id`、background mode、文件、图片、工具、Web Search、File Search、远程 MCP 或多轮服务器状态。`store:false` 关闭 Responses 应用状态存储，但不承诺覆盖 OpenAI 平台的滥用监控或用户组织的数据保留政策；产品隐私文案不得描述为“数据不会被 OpenAI 保留”。

## 4. OpenAI API 契约

首版直接调用：

```text
POST https://api.openai.com/v1/responses
Authorization: Bearer <Keychain API Key>
Content-Type: application/json
```

固定请求策略：

- Provider ID：`openai.responses`；
- 默认模型：`gpt-5.6-terra`；
- reasoning effort：`medium`；
- `store: false`；
- `stream: false`；
- `background: false`；
- `tools: []`；
- `text.format.type: json_schema` 且 `strict: true`；
- `max_output_tokens` 使用满足闭合 Candidate 的有界值；
- canonical safe input 和完整 HTTP body 分别不超过 64 KiB；
- HTTP 响应和提取出的 Candidate 分别有界，首版上限 128 KiB；
- 90 秒超时；不自动重试可能产生费用的 POST。

首版不允许用户输入任意 base URL 或模型名。模型变更只能通过代码中的闭合 allowlist 和对应 Schema/测试发布。设置页显示当前 Provider 与模型，避免用户误认为调用 ChatGPT 订阅；OpenAI API 账单与 ChatGPT 订阅相互独立。

连接测试使用只读模型访问检查，不发送财务输入。连接测试只报告成功、Key 无效、模型无权限、额度/限流、网络或服务错误，不保存响应正文。

## 5. 无自由文本 Structured Outputs

云端模型不能生成最终正文。`AdvisorReportCandidate` 只包含：

- 闭合的 Prism 模板枚举；
- 闭合的场景枚举；
- 输入中已存在的 metric/allocation/goal/proposal ID；
- 有上限的置信度。

Candidate 不包含模型自由文本、名称、数字参数、报告 ID、条目 ID或官方资讯引用。JSON Schema 在每层设置 `additionalProperties: false`，所有字段必填且引用使用动态 enum。候选数组按完整结构 tuple 规范排序，拒绝语义重复。

官方资讯目前只有不透明 hash，没有可供模型判断的标题或结构化事实，因此首版 Advisor 禁止引用资讯；资讯仍由现有事实简报展示。未来必须先建立单独审查的有界官方资讯事实契约，才能加入联合分析。

OpenAI Structured Outputs 只保证 Schema 形状，不是业务授权。响应仍必须经过：

1. HTTP 与 Responses envelope 校验；
2. refusal、incomplete、非 completed 状态处理；
3. 严格 Candidate 解码；
4. exact input 引用、section/template、scenario、proposal 和 confidence 校验；
5. Prism 本地 Renderer 确定性生成中文正文与数字；
6. guarded capability + audit 才能创建最终 `AdvisorReport`。

Provider 只能返回未受信 Candidate，不能构造 validation status、catalog trust root、guarded capability 或最终报告。

## 6. 本地模板 Renderer 与报告

`AdvisorTemplateRenderer` 使用 Prism 拥有的中文模板与被引用的安全事实生成：

- 总结结论；
- 支持证据与反证；
- 优势、风险和数据缺口；
- 压力情景解释；
- 类别级计划；
- 触发与复核条件。

模板不得包含或插入具体证券、交易动作、仓位、目标价、止盈止损、收益保证、凭证、转账或直接执行文案。类别计划只能引用同一账本修订的确定性提案，并跳转到现有人工确认流程。

Renderer version 从 1 开始，发布后的模板文字与格式不可变。未来调整新增版本并保留旧版本实现。最终报告记录 provider、请求模型、响应模型、prompt version、renderer version、input digest、生成时间和 validated 状态。

## 7. 手动生成服务与一致性

`AdvisorAnalysisService` 为 actor，首版同时只允许一个在途任务：

1. 读取当前确定性分析与可选提案；
2. 构建不可变 safe input，记录账本修订与 digest；
3. 从 Keychain 读取 Key 到短生命周期内存；
4. 调用 OpenAI Provider；
5. 检查取消并校验 Candidate；
6. 再次检查当前账本修订、input digest、提案和 Provider 配置；
7. 构造 audit 并 finalize；
8. 原子替换本地最新报告；
9. 发布 UI 成功状态。

账本变化、Key 删除、Provider 设置改变、完整数据删除或用户取消都会使旧结果失效。取消 URLSession 只停止 Prism 等待；请求若已被服务端接收，仍可能产生 API 用量，UI 隐私/费用说明需要如实表达。

失败不会保存 Candidate、原始模型输出、请求正文或半成品报告。

## 8. 最新报告加密保存

首版新增独立、容量为 1 的 `EncryptedLatestAdvisorReportRepository`，沿用现有认证加密、原子替换、owner-only 文件权限和当前设备 Keychain 密钥模式。它不进入完整历史、可读导出或 `.prismbackup`；设置页需明确最新云端报告仅保存在当前 Mac。

加密库只保存最终报告，不保存 API Key、请求正文或原始 Candidate。启动恢复时：

- 读取报告 audit 的账本修订与原始生成时间；
- 如果当前账本修订和公式版本仍匹配，用原生成时间重建 safe input；
- 按报告 renderer version 重新校验、渲染并比较；
- 完全一致才显示为当前报告；
- 账本已变化时显示“数据已变化，请重新生成”，不把旧正文当作当前建议。

完整删除本地数据必须删除报告密文与精确 Keychain 密钥。诊断仍不包含报告正文且不可导出。

## 9. UI

### 9.1 设置页

“OpenAI 云端分析”区域包含：

- Cloud only 与数据离开设备说明；
- API Key `SecureField`；
- 保存、删除、连接测试；
- Provider、默认模型和费用归属；
- 已配置/未配置/测试中/测试结果状态；
- OpenAI 数据政策入口。

删除现有 Ollama 开关、endpoint、model 字段和测试入口。首次引导不再询问本地模型；云端 API 设置不阻塞首次引导，可稍后配置。

### 9.2 分析页

新增“云端财务分析”主卡片：

- 未配置：说明与“前往设置”；
- 可生成：数据摘要、隐私提示、“生成财务分析”；
- 生成中：阶段、取消按钮；
- 成功：生成时间、来源修订、置信度、结构化章节；
- 数据已变化：保留元数据提示并要求重新生成；
- 失败：稳定错误说明和重试。

类别计划只提供“查看确定性计划”，不得直接修改数据或执行交易。

## 10. 错误与日志

稳定错误分类：

- missingKey；
- invalidKey / permissionDenied（401/403）；
- rateLimitedOrQuota（429）；
- timeout；
- networkUnavailable；
- serviceUnavailable（受控 5xx）；
- refusal；
- incompleteResponse；
- responseTooLarge；
- malformedEnvelope；
- invalidCandidate；
- staleLedger；
- cancelled；
- secureStorageFailure。

不向 UI 暴露 OpenAI 原始错误正文。日志只记录固定 operation/event、结果、稳定错误码、耗时和非敏感 HTTP 状态；禁止 API Key、Authorization header、请求/响应正文、response ID、财务值、模型原始输出和本地路径。

首版不自动重试生成 POST，避免不明确的重复费用。用户可显式重试。连接测试可安全重试一次网络失败，但不在后台循环。

## 11. 测试与验收

### 11.1 安全与协议

- Keychain save/read/delete、不可同步、禁止隐式 UI、主线程外访问；
- API Key 不进入任何编码、描述、错误、日志、备份或删除残留；
- safe request golden snapshot 与隐私种子负面检查；
- 精确 OpenAI host/path/TLS、Bearer header、`store:false`、无 tools/background/history；
- strict Structured Outputs Schema 与 Candidate DTO 同步；
- refusal/incomplete/envelope/unknown output item/oversize/HTTP 错误；
- Provider 永远不能直接 finalize。

### 11.2 一致性与存储

- in-flight 合并、取消、Key 删除、账本竞态、配置替换；
- 只有 exact input + guarded Candidate 能保存；
- 最新报告加密往返、错误密钥、篡改、原子替换、owner-only 权限；
- stale 报告不冒充当前报告；
- 完整删除覆盖报告文件和 Keychain 服务。

### 11.3 UI

- 设置全部状态、Key 掩码、连接测试与删除；
- 分析卡片未配置/ready/generating/success/stale/error；
- 取消、重试、类别计划路由；
- 不出现 Ollama、本地模型或后台自动生成文案。

本 MVP 完成后运行 focused、全量 Debug、Release、ASan、TSan、性能门和 arm64 本地包验证。截图继续按用户决定暂缓；MVP 验收不等于商业发布放行。

## 12. 交付顺序

1. 审查并提交 Provider 无关的 structured Candidate、Renderer 和 guarded validation。
2. 删除 Ollama 产品能力并迁移设置/引导/文档。
3. 实现 OpenAI Keychain 与连接测试。
4. 实现 OpenAI Responses Provider。
5. 实现手动生成 actor 与最新报告加密库。
6. 实现设置页和分析页 MVP。
7. 全量验证、arm64 打包与 MVP 交付说明。

自动生成、完整历史/导出、资讯联合分析、Account、高级负债预测和商业发布验收进入后续独立迭代。


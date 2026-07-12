# Prism Beta 官方资讯来源限定设计

> **SUPERSEDED（仅限 Ollama / “无云端 AI”表述）。** 官方来源 allowlist 与网络安全设计仍适用；本地模型路径已移除，云端顾问不接收资讯。当前顾问边界见 [云端设计](2026-07-12-openai-cloud-advisor-mvp-design.md) 与 [实施计划](../plans/2026-07-12-openai-cloud-advisor-mvp.md)。本文件其余原文作为历史记录保留。

**日期：** 2026-07-12  
**状态：** 待书面确认  
**适用版本：** 个人日常使用的高质量 macOS Beta

## 1. 决策与目标

Prism Beta 移除任意用户自定义 RSS/Atom 来源，只允许请求 `OfficialNewsSources.all` 中经过审核的精确来源描述。该决策关闭用户可控域名造成的 DNS rebinding / SSRF TOCTOU 风险，同时保留每日资讯、持仓关系、事实简报和本地 Ollama 分析能力。

正式发行前仍需按发布门禁复核官方来源条款与端点。本设计不声称 DNS、TLS 或上游服务永远不会被攻破；它消除的是 Prism 主动接受攻击者控制域名作为资讯入口的产品能力。

## 2. 产品行为

- 设置页删除“自定义 RSS / Atom”列表、输入表单、权限确认和测试添加操作。
- 设置页保留官方来源开关、条款链接、本地 Ollama、保留期和加密缓存管理。
- `IntelligencePreferences.configuredSources` 只返回 `OfficialNewsSources.all` 的启用/禁用副本。
- 升级启动时无条件删除旧的 `intelligence.customSources` 偏好，不解码、不迁移、不发起网络请求；财务账本、行情缓存、资讯缓存和已有简报不受影响。
- 隐私政策、EULA、来源合规说明和发布门禁删除“用户自定义来源”承诺，并明确 Beta 仅连接审核目录中的官方资讯端点。

## 3. 网络边界

`RSSAtomNewsProvider` 在发送请求前必须验证来源与审核目录中的某一项完全一致。除用户可切换的 `isEnabled` 外，以下审核字段必须全部相等：

- `sourceID`；
- `displayName`；
- `feedURL`；
- `homepageURL` 与 `termsURL`；
- `sourceKind`；
- `languages`；
- `licenseID`；
- `permittedUse`；
- `attributionText`；
- `minimumRefreshSeconds` 与 `maximumEntriesPerResponse`。

仅 `commercialDisplay` 且当前启用的审核来源可以请求。仅伪造相同 `sourceID`、相同主机或相似 URL 均必须失败，并且失败发生在 DNS 与 HTTP 客户端调用之前。HKMA 等许可不足的内置来源保持关闭，不能因构造副本而绕过。

现有 HTTPS 语法、公共地址预检、同源重定向、响应大小、XML 实体与复杂度限制继续作为纵深防御；它们不再承担保护任意用户域名的职责。

## 4. 数据与兼容性

- 不修改 `NewsSourceDescriptor` 的 Codable 格式，确保已有加密资讯缓存和历史简报仍可读取。
- 不删除历史缓存里由旧自定义来源产生的已认证证据；保留期会按现有规则自然淘汰。
- 新刷新永远不会把旧自定义来源加入 `configuredSources`，因此不会再次访问这些域名。
- `NewsSourceKind.userSupplied` 可为旧数据解码兼容而保留，但不再存在产品创建、保存或请求路径。

## 5. 错误处理与用户体验

- 升级清理旧偏好是幂等操作，不弹窗、不阻塞应用启动。
- 官方来源目录校验失败统一返回 `licenseNotPermitted`，不泄露内部网络或 DNS 信息。
- 官方来源全部不可用时继续使用既有离线/过期/部分失败降级，不增加云端 AI 或网页抓取回退。
- 不增加新的用户设置或确认步骤；资讯设置页因移除高风险表单而更简洁。

## 6. 验证要求

必须以测试先行覆盖：

1. 旧自定义来源偏好在初始化时被删除，且不进入 `configuredSources`。
2. 设置页源码和设置策略不再包含自定义来源入口。
3. Provider 接受审核目录中的精确启用来源。
4. Provider 在 DNS/HTTP 前拒绝用户来源、伪造同 ID、变更 feed URL、变更许可或禁用来源。
5. 官方来源、Ollama、缓存读取和每日简报现有测试继续通过。
6. 仓库中不再有生产调用点创建或持久化自定义来源。
7. Debug、Release、ASan、TSan、性能门禁和 arm64 本地打包重新通过。
8. 独立安全复核无 Critical 或 Important 后，才可勾选相应发布门禁。

## 7. 非目标

- 不实现固定 IP + 自定义 SNI/TLS 的独立 HTTP 栈。
- 不新增网页正文抓取、局域网来源发现、OPML 导入或云端来源同步。
- 不改变官方来源的许可状态、内容最小化、关系分析或本地模型安全守卫。
- 不恢复银行/券商直连、自动交易、具体证券推荐、税务申报或家庭协作等永久排除能力。

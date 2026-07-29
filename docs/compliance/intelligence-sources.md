# Prism 官方资讯来源合规记录

**复核日期：** 2026-07-11
**适用范围：** Prism macOS Beta 仅保存和显示 RSS/Atom 标题、有限纯文本摘要、发布时间、来源、署名和原始链接；不抓取网页正文，不复制图片、附件、Logo 或第三方材料。商业发行仍需完成本文件末尾的发行日复核。

## 发布原则

1. `commercialDisplay` 仅表示当前证据支持 Prism 的有限本地展示方式，不代表来源内容没有任何附加条件。
2. 每条事件必须展示来源名称和原始链接；事件详情必须展示 `attributionText` 和条款链接。
3. 条款、端点或归属不明确时，来源保持禁用；不得用聚合服务静默替代。
4. 发行日前重新打开所有官方页面并完成本文末尾复核清单。

## 与云端顾问的隔离

OpenAI Responses API 与 DeepSeek Chat Completions API 是用户显式二选一的 BYOK 财务分析 Provider，不是资讯来源、替代 Feed 或网页抓取回退，也不会互相自动回退。Prism 用 Cloud-Eligible News 三项独立权限隔离本地展示与云端使用：来源必须针对当前 Provider 分别获得云端处理、长期证据保留和导出署名许可，三项全部通过才可参与该 Provider 的顾问请求；一个 Provider 的复核不适用于另一个 Provider。当前内置来源的三项权限全部为 `false`，且 DeepSeek 初始没有合格来源，所以生产请求保持纯财务分析；本地 Daily Brief、来源详情和原始链接仍按各自展示许可运行。

将来的合格来源也只能从北京时间当天 Daily Brief 提供不透明资讯 ID、审核后的来源 ID、有界标题与最多 1,024 UTF-8 字节的截断摘要、发布时间，以及本地确定的关系类型、强度和匿名敞口引用；最多 20 条且合计不超过 24 KiB。原始 URL、作者、来源自由文本名称、许可文本、抓取元数据和未获准资讯不会发送。联合分析先尝试资讯，但资讯刷新或证据加载失败不阻塞纯财务报告。引用 URL、作者与 Account 名称快照只在本地报告渲染、历史保存和用户主动导出中出现。

OpenAI 请求固定模型 `gpt-5.6-sol`，明确设置 `store:false` 并拒绝重定向；默认 API 根地址为官方 `https://api.openai.com/v1`。用户指定自定义 HTTP 或 HTTPS 根地址时，OpenAI API Key、脱敏财务输入与任何合格资讯事实都将发送到该主机，不能继续把其数据处理方默认描述为 OpenAI；HTTP 不提供传输加密，明文读取与篡改风险必须在设置和确认流程中显式披露。地址变化必须撤销既有连接状态、Provider 使用确认与每日自动授权。`store:false` 也不能被描述为 OpenAI 关闭全部数据保留。DeepSeek 请求固定模型 `deepseek-v4-pro`、思考强度 `high` 与 JSON Object，不保存或展示 `reasoning_content`，且不能声称存在与 `store:false` 等价的数据控制。商业发布前必须分别复核两家 Provider 当日条款、数据控制、费用披露和本文件的 Provider 专属资讯许可。

## SEC 新闻稿

- Source ID：`official.sec.press-releases`
- Feed：<https://www.sec.gov/news/pressreleases.rss>
- 官方目录：<https://www.sec.gov/about/rss-feeds>
- 使用政策：<https://www.sec.gov/about/privacy-information>
- 复用说明：<https://www.sec.gov/about/webmaster-frequently-asked-questions>
- 许可结论：启用。SEC 表示官网公共信息可复制或进一步分发，并建议适当引用；政府创建内容和公开 EDGAR 申报可访问和复用。
- 展示范围：标题、有限摘要、日期、来源与原始链接；不使用 SEC seal、Logo 或造成认可/隶属印象。
- 请求政策：Prism 使用可识别产品与联系邮箱的 User-Agent；默认六小时一次，远低于当前每秒十次公平访问阈值，并遵守 `Retry-After`。
- License ID：`SEC-US-GOV-PUBLIC-INFORMATION`

## Federal Reserve Board 新闻稿

- Source ID：`official.federal-reserve.press-all`
- Feed：<https://www.federalreserve.gov/feeds/press_all.xml>
- 官方目录：<https://www.federalreserve.gov/feeds/feeds.htm>
- 网站政策：<https://www.federalreserve.gov/website-linking-policies.htm>
- 许可结论：启用官方 Board 新闻稿的有限元数据展示。美国联邦政府官方作品通常不受美国版权保护；若条目明确标示第三方版权材料，Prism 只保留官方标题和链接，不复制第三方内容。
- 展示范围：标题、有限摘要、日期、来源与原始链接；不得表示 Federal Reserve 对 Prism 的认可。
- 请求政策：默认六小时一次，支持 ETag、Last-Modified 与 `Retry-After`。
- License ID：`FRB-US-GOV-OFFICIAL-CONTENT`

## European Central Bank 新闻

- Source ID：`official.ecb.press`
- Feed：<https://www.ecb.europa.eu/rss/press.html>
- 官方目录：<https://www.ecb.europa.eu/home/html/rss.en.html>
- 版权条款：<https://www.ecb.europa.eu/services/using-our-site/disclaimer/html/index.en.html>
- 许可结论：启用。ECB 允许免费使用直接从其网站取得的信息，但要求准确展示和引用 ECB；用于收费产品时，必须告知用户该信息可从 ECB 网站免费获取。
- 展示要求：固定署名为“来源：European Central Bank；原始信息可在 ECB 网站免费获取”，保留原始链接；修改或派生内容必须明确标为 Prism 分析。
- 排除：带作者姓名的 Working Papers/Occasional Papers 不进入首发内置目录。
- License ID：`ECB-WEBSITE-FREE-USE-WITH-ATTRIBUTION`

## Hong Kong Monetary Authority 新闻稿

- Source ID：`official.hkma.press-releases`
- 官方 RSS 目录：<https://www.hkma.gov.hk/eng/other-information/rss/>
- RSS 地址：<https://www.hkma.gov.hk/eng/other-information/rss/rss_press-release.xml>
- 条款：<https://www.hkma.gov.hk/eng/other-information/terms-and-conditions-of-use/>
- 许可结论：**商业发行默认禁用。** HKMA 网站条款默认只允许非商业展示、下载、复制和打印；其他用途需要事先书面同意。API 条款允许商业软件使用，但 RSS 网站内容不能自动视为 API 授权。
- 当前状态：`personalOnly`、`isEnabled = false`、`HKMA-WEBSITE-CONSENT-REQUIRED`。
- 启用条件：取得 HKMA 对 Prism RSS 标题/有限摘要商业展示的书面同意，或改用明确覆盖该用途的官方 API，并在独立变更中更新证据和测试。

## Beta 官方目录边界

- 任意自定义 RSS/Atom 已从 Beta 移除。这项变更源于 DNS rebinding / SSRF TOCTOU 复核；Prism 不再接受用户可控域名作为资讯入口。
- 只有当前启用、许可用途为 `commercialDisplay`，且所有审核字段与 `OfficialNewsSources.all` 中某一项精确相等的描述才获得请求授权。伪造相同 Source ID、更换端点或许可字段的描述会在 DNS 解析和 HTTP 调用之前被拒绝。
- 旧版本产生且已认证的历史证据可能仍加密保留在本机，直到按现有正常保留策略到期。对应的旧来源不会再被调度或请求。
- 已授权的精确目录端点仍须经过 HTTPS 语法、解析后公共地址、同源重定向、2 MiB 响应和 XML 安全检查。移除可控域名不表示 DNS、TLS 或上游官方服务没有剩余风险；发行日仍必须复核端点和条款。

## 发行复核清单

- [ ] SEC RSS 目录、复用政策和公平访问政策仍与本记录一致。
- [ ] Federal Reserve Feed 可解析，条目没有新增第三方版权限制。
- [ ] ECB Feed 可解析，收费产品告知和署名在事件详情中可见。
- [ ] HKMA 仍保持禁用，除非书面商业许可已归档。
- [ ] 所有启用描述与当日审核目录精确一致，且目录外描述仍在 DNS/HTTP 前被拒绝。
- [ ] 所有启用来源通过 HTTPS、DNS/SSRF、2 MiB、重定向和 XML 安全契约测试。
- [ ] 解锁主窗口完成来源署名、原始链接和条款链接视觉验收。
- [ ] 确认当前内置来源的 `cloudProcessing`、`longTermEvidenceRetention`、`exportAttribution` 仍全部为 `false`；如有来源拟启用，归档三项独立权利证据并复跑网络请求、历史保留和导出署名门禁。
- [ ] 确认每个 Provider 的顾问请求只允许针对该 Provider 复核通过的当天 Daily Brief 最小 Cloud-Eligible News 字段和既定上限，不包含原始 URL、作者、来源自由文本名称、许可文本、抓取元数据或未获准资讯；OpenAI 与 DeepSeek 当日条款、数据控制与 BYOK 费用披露已分别完成发行方复核。

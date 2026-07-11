# Prism 官方资讯来源合规记录

**复核日期：** 2026-07-11
**适用范围：** Prism macOS 商业发行版仅保存和显示 RSS/Atom 标题、有限纯文本摘要、发布时间、来源、署名和原始链接；不抓取网页正文，不复制图片、附件、Logo 或第三方材料。

## 发布原则

1. `commercialDisplay` 仅表示当前证据支持 Prism 的有限本地展示方式，不代表来源内容没有任何附加条件。
2. 每条事件必须展示来源名称和原始链接；事件详情必须展示 `attributionText` 和条款链接。
3. 条款、端点或归属不明确时，来源保持禁用；不得用聚合服务静默替代。
4. 发行日前重新打开所有官方页面并完成本文末尾复核清单。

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

## 用户自定义订阅

- 标记为 `userSupplied`，仅在本机使用。
- UI 固定提示“由用户添加；请确认使用权限”。
- Prism 不将用户订阅加入内置目录，不声明拥有再分发权。

## 发行复核清单

- [ ] SEC RSS 目录、复用政策和公平访问政策仍与本记录一致。
- [ ] Federal Reserve Feed 可解析，条目没有新增第三方版权限制。
- [ ] ECB Feed 可解析，收费产品告知和署名在事件详情中可见。
- [ ] HKMA 仍保持禁用，除非书面商业许可已归档。
- [ ] 所有启用来源通过 HTTPS、DNS/SSRF、2 MiB、重定向和 XML 安全契约测试。
- [ ] 解锁主窗口完成来源署名、原始链接和条款链接视觉验收。

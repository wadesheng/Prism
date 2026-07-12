# Phase D：持仓情报商业发布门禁

**基准日期：** 2026-07-12

**硬件：** MacBook Pro（Apple M4 Pro，14 核，48 GB）

**系统：** macOS 26.5.2（25F84）

**工具链：** Apple Swift 6.3.3

**测试配置：** SwiftPM Release，固定日期与确定性夹具，5 次缓存运行

## 自动化范围

最大负载夹具覆盖：

- 10,000 条 Provider entry 到已验证 `NewsItem` 的规范化；
- 50,000 条确定性持仓关系；
- 365 个每日简报 revision；
- 20 个来源，每来源 500 条；
- 500 条 RSS 最大响应；
- 独立 32 MiB 上限 ChaChaPoly 情报缓存的 CAS 保存与重新读取。

## Release 实测

下表是 Builder-only 根输入改动前顾问契约树的历史性能基线；代码提交 `34a5512` 对应代码树尚未重新运行正式性能脚本，此后的纯文档提交不改变该代码状态，不得把这些数值归因到当前代码树。

| 指标 | 中位数 | 最大值 | 门禁 |
| --- | ---: | ---: | ---: |
| Provider 规范化、去重、关系构建与快照验证 | 1,760.624 ms | 1,781.280 ms | < 2,000 ms |
| 事实简报生成 | 90.871 ms | 98.780 ms | < 500 ms |
| 加密缓存往返 | 317.007 ms | 317.826 ms | < 2,000 ms |
| 加密 CAS 保存 | 304.152 ms | 305.613 ms | < 2,000 ms |
| 热读取 | 12.018 ms | 13.670 ms | < 2,000 ms |
| 独立仓库冷启动解密验证 | — | 1,962.071 ms | < 2,500 ms |
| 500 条 RSS 解析 | 115.803 ms | 120.432 ms | < 500 ms |
| 加密文件大小 | — | 30,612,498 bytes | < 32 MiB |
| 进程最大常驻内存 | — | 466,796,544 bytes | < 512 MiB |

热读取每次重新读取有界密文并计算 SHA-256；只有密文指纹与上次已认证内容一致时，才复用 actor 内的已验证状态。元数据被伪造也不能绕过密文变更检测。冷启动指标使用新建仓库实例，覆盖真实解密、JSON 解码和全部领域校验。保存路径使用 owner-only advisory lock 包住跨实例 CAS 读取、revision 检查和原子替换。

## 自动化发布检查

2026-07-12 官方资讯边界 Task 4 在当时包含 Tasks 1–3 的树上重新执行全部自动化门禁。官方来源专项选择为 47 项测试、8 个套件、零失败；当时 Debug、Release、Address Sanitizer 和 Thread Sanitizer 均为 734 项测试、83 个套件、零失败。

- [x] 官方资讯边界 Task 4 在当时树运行 Debug 全量测试：734 项测试、83 个套件、零失败。
- [x] 官方资讯边界 Task 4 在当时树运行 Release 全量测试：734 项测试、83 个套件、零失败。
- [x] 官方资讯边界 Task 4 在当时树分别运行 Address Sanitizer 与 Thread Sanitizer：两者均为 734 项测试、83 个套件、零失败。
- [x] 官方资讯边界 Task 4 在当时树运行 `./script/run_performance_gates.sh`；五个独立 Release 性能门禁全部通过。
- [x] 官方资讯边界 Task 4 在当时树运行 `./script/package_release.sh --local`；Release 构建和包内校验通过，产物为 arm64-only Mach-O，严格深度签名校验退出 0。
- [x] 官方资讯边界 Task 4 在当时树完成最终 `git diff --check`。

### 完整财务顾问契约当前批次

本批只完成安全输入/报告领域/隐私投影，不调用模型、不归档顾问报告、不暴露顾问 UI。完整夹具固定为 66 个白名单指标（含 25 个压力测试指标），并通过负面测试排除账本实体名称、证券标识、估值/汇率来源、备注、UUID、交易原始及归一化金额和内部领域结构。根输入只允许 `AdvisorInputBuilder` 构造、仅可编码且不可从外部 JSON 解码。当前输入与证据目录的独立 golden digest 分别为 `fe44d6cfcd93ca5e0d32e0eaeb7b009e4ff95e248b56498c286a39545c17c786` 和 `56a6627ca2ca1ac74e923a182fee3172f69448426f8a0c10de34b6969788e6e4`。

信任链固定为“不受信 `AdvisorReportCandidate` → 创建候选时的精确受信 `AdvisorAnalysisInput` 与证据目录 → 重新校验 revision、formula、digest、引用、置信度和本机 Ollama audit → 验证后的 `AdvisorReport`”。候选自身或自洽伪造目录不能成为授权根。置信度上限公式为 `min(completeness, freshness, consistency)`，具体分支与证据见 `docs/TESTING.md`。

- [x] 代码提交 `34a5512` 对应代码树的三组顾问契约专项分别通过 8、15、7 项测试，共 30 项、零失败；此后的纯文档提交不改变受测代码。此前 5 个根 decode 测试随根输入改为 Builder-only、不可 `Decodable` 而由安全 API 契约替代，不计入当前数量。
- [x] 代码提交 `34a5512` 对应代码树的 Debug 全量测试：798 项测试、90 个套件、零失败；此后的纯文档提交不改变受测代码。
- [ ] 当前代码树重新运行 Release 全量测试；此前 803 项/90 套件只属于 Builder-only 改动前顾问契约树。
- [ ] 当前代码树重新运行 `./script/run_performance_gates.sh`；上方五门指标只属于 Builder-only 改动前顾问契约树。
- [ ] 当前顾问契约树重新运行 Address Sanitizer 与 Thread Sanitizer；此前 734 项/83 套件结果只属于官方资讯边界当时树。
- [ ] 当前顾问契约树重新打包并验证 arm64-only 本地 Release、Hardened Runtime 与严格签名；此前包与签名结果只属于官方资讯边界当时树。
- [ ] 完整财务顾问 Provider 调用本机 Ollama 并通过端到端输出守卫。
- [ ] 验证后的顾问报告进入独立加密归档，并覆盖恢复与导出边界。
- [ ] “分析”页顾问报告、手动生成和运行时每日生成入口完成 UI 与交互验收。

本批没有新增截图证据。用户允许个人 Beta 暂按日志与自动化验证，浅色/深色/提高对比度截图和完整键盘交互仍保持开放；顾问 Provider、归档和 UI 也不得因上述契约门禁通过而视为完成或商业放行。

## 安全、隐私与许可

- [x] SEC、Federal Reserve、ECB 与 HKMA 官方条款已记录在 `docs/compliance/intelligence-sources.md`；HKMA 商业展示保持禁用。
- [x] 内置来源只保存标题、有限纯文本摘要、日期、署名与原始链接，不抓取网页正文、图片、附件或付费墙内容。
- [x] RSS/Atom 具备 HTTPS、DNS/SSRF、同源重定向、2 MiB、XML 实体与复杂度边界。
- [x] Beta 已移除任意用户 RSS/Atom 输入；升级时删除旧偏好，新刷新以审核目录重建来源集合，不再请求缓存中的旧来源。
- [x] Provider 在网络之前比较完整不可变审核描述；目录外、同 ID 伪造、端点/许可变更或禁用的描述均返回 `licenseNotPermitted`，自动化证据确认 DNS resolver 与 HTTP client 调用数均为零。
- [x] Ollama 只允许 HTTP loopback，不发现 LAN 服务，不存在 OpenAI 或其他云端回退。
- [x] 本地模型输出经过 Schema、引用/指标和禁止具体证券建议三层守卫；失败输出不进入简报。
- [x] 情报缓存使用独立 Keychain 密钥、ChaChaPoly、SHA-256 密文指纹、owner-only 权限与跨实例 CAS 锁；清除操作不影响账本和行情缓存。
- [x] 双层本地诊断仅保存在当前 Mac：固定统一日志事件 + 独立加密 `diagnostics.enc`；最近 100 条、无复制/分享/导出，且备份和可读导出均排除诊断。
- [ ] 发行当天重新复核所有启用来源条款、端点与 User-Agent 联系方式。
- [x] 独立安全审查覆盖 `ecb0031^..f567794`，确认没有硬编码密钥、隐蔽抓取、明文情报或云端回退；无 Critical、Important 或 Minor 发现。

2026-07-12 官方来源专项还覆盖旧自定义来源删除、缓存来源按审核目录对账、商业展示许可默认值、精确端点固定、公共 HTTPS/SSRF/DNS/同源重定向策略、加密情报仓库、loopback-only Ollama 和刷新服务的 fail-closed 行为；47 项测试、8 个套件全部通过。独立审查随后复核提交范围 `ecb0031^..f567794`，未发现 Critical、Important 或 Minor 问题，因而关闭上方独立安全审查项。

## 产品与人工验收

- [ ] 980×640 与 1180×760 主窗口已在浅色、深色、提高对比度下逐项截图检查。
- [ ] Settings 窗口已在浅色、深色、提高对比度下检查，无截断或不可达操作。
- [ ] 键盘遍历、列表选择、工具栏快捷操作与焦点顺序完成验收。
- [x] 八个已实现工作区按侧栏顺序提供唯一且可发现的 `⌘1`…`⌘8` 菜单命令；类型安全的选择路由已有自动化覆盖。
- VoiceOver：不适用（用户明确不要求该能力，不作为发布门禁）。
- [x] 缓存损坏先显示错误，只有显式操作才允许重建；用户清除后仓库可继续保存。
- [x] 离线、部分失败、过期关系、未授权来源与本地 AI 不可用均有显式降级状态。
- [x] 独立代码审查无 Critical 或 Important 发现。
- [x] 原创 App 图标、版本号、公开支持入口、隐私政策与 EULA 草案已纳入仓库。
- [x] 此前官方资讯边界当时树的本地 arm64-only ad-hoc Release 包已验证 Hardened Runtime、严格签名、空 entitlement、精确包内容和完整版本元数据；该历史结果尚未归因到当前顾问契约树。该模式隔离使用 `Prism Development` 数据目录与 owner-only 开发密钥文件，不作为正式安全验收。
- [x] 2026-07-12 此前官方资讯边界当时树的本地发行包真实进程保持运行并创建一个 AppKit 窗口；实时统一日志捕获到账本、行情和日报固定事件，未出现业务字段或崩溃。该历史结果尚未归因到当前顾问契约树。桌面控制桥读取窗口时关闭；用户同意当前个人 Beta 迭代先采用日志验收并在发现 UI 问题后反馈，因此截图项仍保持未勾选，也不据此放行商业发布。
- [x] 正式代码路径的 Data Protection Keychain 查询禁止隐式交互并在后台执行；API Key 与账本/缓存密钥采用相同策略。
- [ ] Developer ID profile 已嵌入且授权 application/team identifier，并在干净 Mac 完成 Data Protection Keychain 新建、重启读取与删除 smoke test。
- [ ] 发行方已完成隐私政策、EULA、法律主体和公开 URL 的最终法律审阅。
- [ ] Developer ID 签名、安全时间戳、notarization、stapling 与干净 Mac Gatekeeper 验证完成。

## 当前结论

**未达到商业发布放行状态。** 代码提交 `34a5512` 对应代码树的新鲜证据只有三组专项共 30 项测试与 Debug 全量 798 项测试/90 个套件，均零失败；此后的纯文档提交不改变受测代码。Builder-only 改动前顾问契约树的 Release 803 项/90 套件与五个独立性能门，以及更早官方资讯边界当时树的 ASan/TSan 734 项/83 套件、本地 arm64 Release 包、Hardened Runtime、严格签名和真实进程/日志验收均仅为历史证据；当前代码树尚未重新运行这些门禁，因此不得归因到当前代码树。完整顾问 Provider、加密归档与 UI、视觉与键盘交互验收、发行日来源条款复核、法律审阅、Developer ID、notarization/stapling 与干净 Mac 验收仍未完成。所有未勾选项完成前不得描述为可商业发布。

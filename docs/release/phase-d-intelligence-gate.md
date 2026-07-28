# Phase D：持仓情报与 OpenAI 云端顾问发布门禁

**基准日期：** 2026-07-13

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

下表是 2026-07-13 云端 MVP 历史树的 Phase D 性能证据；当时正式五进程 Release 性能脚本全部通过。当前发布入口已经扩展为七个独立 Release 性能门，新增 Account/Transfer 与 5,000 份顾问报告历史门；2026-07-14 Issue #22 收口树七门全部通过，最新值见 `docs/TESTING.md`。

| 指标 | 中位数 | 最大值 | 门禁 |
| --- | ---: | ---: | ---: |
| Provider 规范化、去重、关系构建与快照验证 | 1,723.100 ms | 1,737.490 ms | < 2,000 ms |
| 事实简报生成 | 77.840 ms | 79.903 ms | < 500 ms |
| 加密缓存往返 | 310.041 ms | 316.330 ms | < 2,000 ms |
| 加密 CAS 保存 | 298.071 ms | 303.781 ms | < 2,000 ms |
| 热读取 | 11.967 ms | 14.231 ms | < 2,000 ms |
| 独立仓库冷启动解密验证 | — | 1,935.607 ms | < 2,500 ms |
| 500 条 RSS 解析 | 114.837 ms | 116.089 ms | < 500 ms |
| 进程最大常驻内存 | — | 469,254,144 bytes | < 512 MiB |

同一次历史五进程脚本的其余门：Phase B 中位 22.918 ms、最大 23.724 ms；Phase C 应用中位 20.006 ms、最大 20.365 ms，加密中位 341.586 ms、最大 342.247 ms；CSV Import 预览 2,225.373 ms、应用 12.386 ms；Backup seal 90.666 ms、open 92.128 ms。全部通过各自门槛，完整表见 `docs/TESTING.md`。

热读取每次重新读取有界密文并计算 SHA-256；只有密文指纹与上次已认证内容一致时，才复用 actor 内的已验证状态。元数据被伪造也不能绕过密文变更检测。冷启动指标使用新建仓库实例，覆盖真实解密、JSON 解码和全部领域校验。保存路径使用 owner-only advisory lock 包住跨实例 CAS 读取、revision 检查和原子替换。

## 自动化发布检查

2026-07-12 官方资讯边界 Task 4 在当时包含 Tasks 1–3 的树上重新执行全部自动化门禁。官方来源专项选择为 47 项测试、8 个套件、零失败；当时 Debug、Release、Address Sanitizer 和 Thread Sanitizer 均为 734 项测试、83 个套件、零失败。

- [x] 官方资讯边界 Task 4 在当时树运行 Debug 全量测试：734 项测试、83 个套件、零失败。
- [x] 官方资讯边界 Task 4 在当时树运行 Release 全量测试：734 项测试、83 个套件、零失败。
- [x] 官方资讯边界 Task 4 在当时树分别运行 Address Sanitizer 与 Thread Sanitizer：两者均为 734 项测试、83 个套件、零失败。
- [x] 官方资讯边界 Task 4 在当时树运行 `./script/run_performance_gates.sh`；五个独立 Release 性能门禁全部通过。
- [x] 官方资讯边界 Task 4 在当时树运行 `./script/package_release.sh --local`；Release 构建和包内校验通过，产物为 arm64-only Mach-O，严格深度签名校验退出 0。
- [x] 官方资讯边界 Task 4 在当时树完成最终 `git diff --check`。

### 多 Provider BYOK 云端顾问当前批次

当前实现初始不选择 Provider，用户显式选择固定 `openai.responses` / `gpt-5.6-sol` 或 `deepseek.chat-completions` / `deepseek-v4-pro`。两把 BYOK 凭据使用当前构建 owner-only 主 SQLite 数据库中的独立记录，仅留当前 Mac；切换时不删除另一把 Key。Prism 运行时不读取或写入 Keychain。除手动生成外，用户可在完成所选 Provider 的版本化显式授权后开启仅限 Prism 活动期间的北京时间每日调度；自动任务先尝试刷新该 Provider 合格的 Daily Brief，失败时降级为纯财务报告，不创建后台进程、不自动重试、自动回退或发送系统通知。

发送输入的完整字段路径、类型、允许匿名 metric ID、禁止字段、`store:false` 边界与信任链见 `docs/TESTING.md` 和应用内可展开披露。UI 明确会发送相应脱敏值类别，但不展示本次请求的当前 exact 数值预览。请求拒绝全部重定向，云端 Candidate 只能选择闭集模板与受信证据 ID；中文展示文本和数值由本地确定性渲染。所有验证后报告以专用密钥和认证加密格式保存在 `advisor-history.enc`，最多 5,000 份且不自动淘汰；密钥与 epoch 状态保存在主数据库，完整历史进入协调加密备份，只有用户明确导出时才产生未加密 Markdown、HTML 或 JSON 副本。因报告、密钥与 epoch 属于同一 Application Support 回滚单元，此结构不承诺独立静态数据保密或完整目录回滚检测。

- [x] Tasks 1–8 已完成并分别提交：结构化信任链、本地模型移除、Keychain、严格 Responses Provider、加密最新报告、生成/恢复 actor、生命周期/彻底删除、设置与分析 UI。这里的 “Keychain” 是当时任务名与历史证据，现行存储决定已由 ADR 0046 取代。
- [x] 当前云端 MVP Debug 全量：958 项测试、107 个套件、零失败。
- [x] 当前云端 MVP Release 全量：958 项测试、107 个套件、零失败。
- [x] 当前最终树 Address Sanitizer：958 项/107 套件/零失败，无 sanitizer 报告。
- [x] 当前最终树 Thread Sanitizer 最终复跑：958 项/107 套件/零失败，无 race 报告；此前文档中间态 3 个断言和 lock 取消时序 1 个失败均修复后再完整复跑。
- [x] 云端 MVP 历史树五进程 Release 性能门通过；2026-07-14 Issue #22 收口树七门入口也已通过，新增 Account/Transfer 与 5,000 份顾问历史数值见 `docs/TESTING.md`。
- [x] `package_release --local` 通过；Mach-O 64-bit arm64、`lipo` 仅 `arm64`，严格 codesign 有效并满足 designated requirement。该产物为 ad-hoc local，不是 Developer ID/notarized。
- [x] `build_and_run.sh --verify` 的 build、launch 与 `pgrep` 通过；脚本不读取日志或断言 fault。
- [x] 已记录 2026-07-13 单次手工 `/usr/bin/log show` 证据：在当次有界窗口观察到 `app_launched`、`ledger_opened`、`market_data_refreshed`、`daily_brief_generated` 为 succeeded，且未观察到 Prism 自有 fault。该观察依赖当时账本/配置，不是可重复脚本门禁。系统 AppIntents `com.apple.linkd.autoShortcut` Code 4097 为非阻断环境日志。见 `docs/release/evidence/2026-07-13-openai-advisor-mvp-log-smoke.md`。
- [x] 最终三路独立审查均 READY：产品范围 27 项/3 套件、隐私安全 202 项/23 套件、代码质量 60 项/5 套件；三路均无 Critical / Important。
- [ ] 截图按用户决定跳过；浅色/深色/提高对比度和完整键盘交互不在本轮证据中。

上述自动化与日志门曾在该批当时最终树新鲜复跑，不依赖 2026-07-12 的 798/90 历史证据；它们早于 ADR 0046 的本地秘密存储变更。现行树必须重新完成下列数据库存储专项与全量回归后才能形成新证据。当前目标仍是高质量个人 Beta MVP，不是商业发布放行。

## 安全、隐私与许可

- [x] SEC、Federal Reserve、ECB 与 HKMA 官方条款已记录在 `docs/compliance/intelligence-sources.md`；HKMA 商业展示保持禁用。
- [x] 内置来源只保存标题、有限纯文本摘要、日期、署名与原始链接，不抓取网页正文、图片、附件或付费墙内容。
- [x] RSS/Atom 具备 HTTPS、DNS/SSRF、同源重定向、2 MiB、XML 实体与复杂度边界。
- [x] Beta 已移除任意用户 RSS/Atom 输入；升级时删除旧偏好，新刷新以审核目录重建来源集合，不再请求缓存中的旧来源。
- [x] Provider 在网络之前比较完整不可变审核描述；目录外、同 ID 伪造、端点/许可变更或禁用的描述均返回 `licenseNotPermitted`，自动化证据确认 DNS resolver 与 HTTP client 调用数均为零。
- [x] 本地模型、Ollama、loopback AI 与资讯 narrative 生产路径已移除。
- [x] 资讯只保存与展示确定性事实；旧 narrative 仅保留解码兼容且新编码省略。
- [x] 历史树的情报缓存曾使用独立 Keychain 密钥、ChaChaPoly、SHA-256 密文指纹、owner-only 权限与跨实例 CAS 锁；该项只保留当时证据。
- [x] 现行树确认情报缓存专用密钥位于 owner-only 主 SQLite 数据库，应用运行时无 Keychain 调用；ChaChaPoly、SHA-256 密文指纹、跨实例 CAS 锁和“清除不影响账本/行情缓存”回归通过，并明确不把同目录密钥视为独立静态数据保密边界。
- [x] 双层本地诊断仅保存在当前 Mac：固定统一日志事件 + 独立加密 `diagnostics.enc`；最近 100 条、无复制/分享/导出，且备份和可读导出均排除诊断。
- [ ] 发行当天重新复核所有启用来源条款、端点与 User-Agent 联系方式。
- [x] 历史官方资讯安全审查覆盖 `ecb0031^..f567794`，确认没有硬编码密钥、隐蔽抓取或明文情报；该审查早于 OpenAI 云端 MVP，不能替代本批最终隐私/安全复核。

2026-07-12 官方来源专项还覆盖旧自定义来源删除、缓存来源按审核目录对账、商业展示许可默认值、精确端点固定、公共 HTTPS/SSRF/DNS/同源重定向策略、加密情报仓库、loopback-only Ollama 和刷新服务的 fail-closed 行为；47 项测试、8 个套件全部通过。独立审查随后复核提交范围 `ecb0031^..f567794`，未发现 Critical、Important 或 Minor 问题，因而关闭上方独立安全审查项。

## 产品与人工验收

- [ ] 980×640 与 1180×760 主窗口已在浅色、深色、提高对比度下逐项截图检查。
- [ ] Settings 窗口已在浅色、深色、提高对比度下检查，无截断或不可达操作。
- [ ] 键盘遍历、列表选择、工具栏快捷操作与焦点顺序完成验收。
- [x] 八个已实现工作区按侧栏顺序提供唯一且可发现的 `⌘1`…`⌘8` 菜单命令；类型安全的选择路由已有自动化覆盖。
- VoiceOver：不适用（用户明确不要求该能力，不作为发布门禁）。
- [x] 缓存损坏先显示错误，只有显式操作才允许重建；用户清除后仓库可继续保存。
- [x] 离线、部分失败、过期关系与未授权来源均有显式降级状态。
- [x] 当前最终文档/证据 diff 的独立产品范围、隐私安全和代码质量审查均 READY，且无 Critical 或 Important；详细专项计数见上方当前批次。
- [x] 原创 App 图标、版本号、公开支持入口、隐私政策与 EULA 草案已纳入仓库。
- [x] 当前云端 MVP 最终树的本地 arm64-only ad-hoc Release 包已通过包内、架构和严格深度签名验证；仅用于本地验证，不是 Developer ID、notarized 或干净 Mac 发行证据。
- [x] 当前云端 MVP `build_and_run.sh --verify` 的 build、launch 与 `pgrep` 通过。另有一次单独手工日志窗口观察到四项固定事件 succeeded 且未观察到 Prism 自有 fault；系统 AppIntents Code 4097 为非阻断环境噪声。该日志观察不是脚本门禁。截图按用户决定跳过且仍不据此放行商业发布。
- [x] 历史正式代码路径的 Data Protection Keychain 查询曾验证禁止隐式交互并在后台执行；该项只保留当时证据，现行架构不再使用该路径。
- [x] 现行代码与打包产物确认 Prism 运行时不读写 Keychain；账本/缓存/报告/诊断密钥、Provider API Key 和顾问 epoch 均在构建隔离的 owner-only 主 SQLite 数据库完成新建、重启读取、单项删除和彻底删除测试。
- [ ] Developer ID profile 已嵌入且授权 application/team identifier，并在干净 Mac 完成 owner-only 主数据库、三种数据根隔离、无 Prism 运行时 Keychain 项和彻底删除 smoke test。
- [ ] 发行方已完成隐私政策、EULA、法律主体和公开 URL 的最终法律审阅。
- [ ] Developer ID 签名、安全时间戳、notarization、stapling 与干净 Mac Gatekeeper 验证完成。

## 当前结论

**已完成 OpenAI BYOK 顾问个人 Beta、完整历史/导出、资讯联合分析、Account 模型与每日自动分析实现，但未达到商业发布放行状态。** 历史测试数字仅代表当时基线；本轮变更以后续测试记录为准。产品功能完成不等于法律或商业发布批准。截图按用户决定跳过；发行日来源与 OpenAI 条款复核、法律审阅、Developer ID、notarization/stapling 和干净 Mac 验收仍开放，所有商业发布门禁完成前不得描述为可商业发布。

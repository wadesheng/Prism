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

| 指标 | 中位数 | 最大值 | 门禁 |
| --- | ---: | ---: | ---: |
| Provider 规范化、去重、关系构建与快照验证 | 1,754.502 ms | 1,771.679 ms | < 2,000 ms |
| 事实简报生成 | 94.605 ms | 95.994 ms | < 500 ms |
| 加密缓存往返 | 318.430 ms | 322.577 ms | < 2,000 ms |
| 加密 CAS 保存 | 305.940 ms | 310.634 ms | < 2,000 ms |
| 热读取 | 12.486 ms | 14.247 ms | < 2,000 ms |
| 独立仓库冷启动解密验证 | — | 1,965.630 ms | < 2,500 ms |
| 500 条 RSS 解析 | 116.999 ms | 118.526 ms | < 500 ms |
| 加密文件大小 | — | 30,612,498 bytes | < 32 MiB |
| 进程最大常驻内存 | — | 467,468,288 bytes | < 512 MiB |

热读取每次重新读取有界密文并计算 SHA-256；只有密文指纹与上次已认证内容一致时，才复用 actor 内的已验证状态。元数据被伪造也不能绕过密文变更检测。冷启动指标使用新建仓库实例，覆盖真实解密、JSON 解码和全部领域校验。保存路径使用 owner-only advisory lock 包住跨实例 CAS 读取、revision 检查和原子替换。

## 自动化发布检查

2026-07-12 Task 4 在包含官方资讯边界 Tasks 1–3 的当前树上重新执行全部自动化门禁。官方来源专项选择为 47 项测试、8 个套件、零失败；Debug、Release、Address Sanitizer 和 Thread Sanitizer 均为 734 项测试、83 个套件、零失败。

- [x] Task 4 在当前树运行 Debug 全量测试：734 项测试、83 个套件、零失败。
- [x] Task 4 在当前树运行 Release 全量测试：734 项测试、83 个套件、零失败。
- [x] Task 4 在当前树分别运行 Address Sanitizer 与 Thread Sanitizer：两者均为 734 项测试、83 个套件、零失败。
- [x] Task 4 运行 `./script/run_performance_gates.sh`；五个独立 Release 性能门禁全部通过。
- [x] Task 4 运行 `./script/package_release.sh --local`；Release 构建和包内校验通过，产物为 arm64-only Mach-O，严格深度签名校验退出 0。
- [x] Task 4 完成最终 `git diff --check`。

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
- [x] 本地 arm64-only ad-hoc Release 包已验证 Hardened Runtime、严格签名、空 entitlement、精确包内容和完整版本元数据；该模式隔离使用 `Prism Development` 数据目录与 owner-only 开发密钥文件，不作为正式安全验收。
- [x] 2026-07-12 本地发行包真实进程保持运行并创建一个 AppKit 窗口；实时统一日志捕获到账本、行情和日报固定事件，未出现业务字段或崩溃。桌面控制桥读取窗口时关闭；用户同意当前个人 Beta 迭代先采用日志验收并在发现 UI 问题后反馈，因此截图项仍保持未勾选，也不据此放行商业发布。
- [x] 正式代码路径的 Data Protection Keychain 查询禁止隐式交互并在后台执行；API Key 与账本/缓存密钥采用相同策略。
- [ ] Developer ID profile 已嵌入且授权 application/team identifier，并在干净 Mac 完成 Data Protection Keychain 新建、重启读取与删除 smoke test。
- [ ] 发行方已完成隐私政策、EULA、法律主体和公开 URL 的最终法律审阅。
- [ ] Developer ID 签名、安全时间戳、notarization、stapling 与干净 Mac Gatekeeper 验证完成。

## 当前结论

**未达到商业发布放行状态。** 当前树的官方资讯专项、独立安全审查、Debug/Release 全量测试、ASan/TSan、五个独立 Release 性能门禁、Release 构建、本地 arm64 发行包与严格签名校验均已通过。完整视觉与键盘交互验收、发行日来源条款复核、法律审阅、Developer ID、notarization/stapling 与干净 Mac 验收仍未完成。所有未勾选项完成前不得描述为可商业发布。

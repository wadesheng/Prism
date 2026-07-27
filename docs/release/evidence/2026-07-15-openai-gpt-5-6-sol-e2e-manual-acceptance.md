# 2026-07-15 OpenAI `gpt-5.6-sol` 真实 BYOK 人工验收

## 结论

**FAILED**。本轮唯一一次可能计费的 OpenAI Responses 手动请求已发出，但 Prism 显示“已达到速率或额度限制”。按事前约定，本轮不重试；没有生成、验证或保存顾问报告。

本记录只证明个人 Beta 功能级真实 API 链路的已执行部分，不是 Developer ID、Data Protection Keychain、公证、Gatekeeper、商业发布或干净 Mac 验收证据。

## 固定输入与隐私边界

- 基线提交：`a38ce69b8639a517bf7c3e79c1de50f98f4d2adc`；验收树包含尚未提交的 `gpt-5.6-sol` 与隔离验收改动。
- 使用独立临时应用数据目录和显式 E2E Keychain 命名空间；未读取或改写既有 Prism 开发数据。
- 使用最小合成 CNY 账本：一个合成机构、一个带目标现金上限且现金高于上限的账户、一项归属现金资产及一项未归属非现金资产。本文不记录名称、金额、内部标识或本地路径。
- API Key 只由用户输入 Prism SecureField；未进入聊天、终端、文件、截图或验收文档，也未通过辅助功能读取。
- 本地预览显示 0 条合格资讯事实；允许范围只有固定结构化组。预览明确排除资讯 URL、作者、自由文本来源名、许可/抓取元数据、资产名称、证券代码、Account/Institution 名称、逐 Account 余额、Transfer 明细、金融账号、内部 UUID、备注和路径。
- 每日自动分析全程关闭。

## 构建与测试门禁

- 最终 `swift test`：**1128 tests / 126 suites / 0 failures**。
- 最终 `./script/package_release.sh --local`：成功；本地 Release bundle 与版本化 ZIP 生成并通过仓库校验。
- 本地产物是 arm64 ad-hoc 包。它的空 entitlement 按设计不能访问 Data Protection Keychain；本轮新增的显式 `PRISM_E2E_KEYCHAIN_NAMESPACE` 仅在未配置发行 profile 的 E2E 模式使用隔离的本机登录钥匙串。默认开发行为和正式 Developer ID 的 Data Protection Keychain 路径保持不变。
- 隔离 Keychain 专项：**41 tests / 5 suites / 0 failures**；默认服务名、Data Protection 查询策略、E2E 非同步/本机限定策略和非法命名空间 fail-closed 均有覆盖。

## 人工步骤结果

| 验收点 | 结果 | 脱敏证据 |
| --- | --- | --- |
| 固定模型 | PASS | 设置页显示 `gpt-5.6-sol` |
| 凭据保存 | PASS | 输入后状态为“已安全保存”，SecureField 未回显 |
| 连接测试 | PASS | Prism 显示“连接成功，凭证与模型访问可用” |
| 每日自动分析 | PASS | 请求前后均显示“已关闭” |
| 发送预览 | PASS | 0 条资讯事实，仅固定白名单结构化组 |
| 唯一一次手动请求 | FAIL | Prism 显示速率或额度限制；未记录原始状态、响应正文、响应 ID 或请求正文 |
| 本地报告验证与中文渲染 | NOT RUN | Provider 失败，无候选报告 |
| 报告历史 | PASS（失败关闭） | 展开历史显示“尚无已保存的分析报告” |
| 重启恢复且无第二次请求 | NOT RUN | 无已保存报告可恢复 |
| 删除 API Key | PASS | 经用户当时确认后通过 Prism UI 删除，状态恢复为“未配置” |
| 删除 Key 后保留报告 | NOT RUN | 本轮没有报告 |

## 日志与清理

- 最终 Prism 进程的 `com.wadesheng.Prism` subsystem 未观察到 error 或 fault。
- 同一进程存在 macOS/AppKit/AppIntents、TextInputUI、BaseBoard 和系统 SQLite detached-signature 相关日志；这些不是 Prism 自有 subsystem，不能表述为“全系统零错误”。
- 未保留含合成金额、名称或路径的截图。
- API Key 已通过 Prism UI 删除；隔离回滚锚点和临时应用数据在本记录写入后清理。

## 下一轮前置条件

先在 OpenAI 项目侧解决速率或额度限制。由于本轮已经消耗唯一一次请求授权，任何再次发送都必须获得新的明确许可；不得把连接测试成功误当成生成成功，也不得复用本记录宣称端到端通过。

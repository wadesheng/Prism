# Prism

> 本地优先的 macOS 个人财富决策台。
>
> *A local-first personal wealth decision workspace for macOS.*

[![CI](https://github.com/wadesheng/Prism/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/wadesheng/Prism/actions/workflows/ci.yml)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)
![Swift 6.2+](https://img.shields.io/badge/Swift-6.2%2B-F05138?logo=swift&logoColor=white)

Prism 面向低频、长期的个人财富判断：把资产、负债、现金安全、风险、目标与配置放进同一个可追溯工作区，同时避免把不完整数据包装成确定结论。

当前项目是由 `@wadesheng` 独立维护和使用的**个人 Beta**，运行平台为 Apple Silicon Mac。

> [!IMPORTANT]
> 源码公开可见，但**不是开源软件**。本仓库不接受外部 Pull Request、功能请求或代码贡献，不提供可公开使用的二进制发行版，也不因公开展示源码而授予公众编译、运行、修改或分发权。完整边界见 [LICENSE](LICENSE)。

## 为什么是 Prism

常见财务工具往往偏向逐笔记账、实时行情或交易执行。Prism 选择另一条路径：

- **低频决策，而非每日记账**：关注月度、季度和长期财富状态；
- **证据先于结论**：所有分析绑定账本修订、日期、币种、公式版本与数据完整性；
- **本地确定性优先**：核心账本、分析、规划和报告不依赖云端模型；
- **用户显式控制**：缺失数据不猜测，外部请求不静默启用，真实账本不被模拟结果改写；
- **边界可见**：事实、关系与推断分开呈现，不把分析结果包装成交易建议。

Prism 的目标不是告诉用户“买什么”，而是帮助用户看清：现在拥有什么、证据是否可靠、风险在哪里，以及下一项值得复核的决定是什么。

## 核心能力

### 可信财富账本

- 维护资产、负债、机构和账户，支持 CNY、HKD 与 USD 报告币种；
- 保存估值证据、现金转账、资产与负债历史，不用覆盖编辑抹去审计轨迹；
- 通过现金与证券 CSV 对账，并明确保留未解决项；
- 按复核频率管理数据新鲜度，冻结可追溯的月末财务基线。

### 确定性分析

- 计算财务健康、盈亏、时间/资金加权收益、波动率、最大回撤和风险贡献；
- 区分账户集中度、资产类别集中度与用户目标区间产生的配置偏差；
- 运行用户自定义压力情景，不内置隐藏市场预测；
- 明确区分阻止计算的必填数据与只影响分析深度的选填数据。

计算定义和边界见 [分析公式](docs/ANALYSIS_FORMULAS.md)。

### 规划与复盘

- 管理财务目标、类别级行动计划与事实复盘；
- 基于明确现金事项生成未来 90 天现金安全区间；
- 从冻结基线创建版本化长期财富情景，比较退休覆盖与投入需求；
- 生成月报、季报、年度回顾，并提供本地提醒与全局搜索。

### 本地数据控制

- 财务账本、缓存、顾问历史和诊断数据默认保存在当前 Mac；
- 支持独立口令保护的 `.prismbackup`，以及 JSON、CSV、Markdown、HTML 可读导出；
- 可从应用内删除当前构建管理的数据、偏好、通知和登录项；
- 不包含广告、用户画像、远程遥测或自动崩溃上传。

认证加密可检测错误密钥、篡改与格式损坏，但密钥和密文位于同一
Application Support 数据空间；本地静态保密仍依赖 macOS 用户账户、磁盘加密
和 owner-only 文件权限。完整说明见 [隐私政策草案](docs/legal/PRIVACY.md)。

### 可选外部能力

- 自动获取 ECB 参考汇率；
- 在用户提供凭据并确认数据许可后，从 Twelve Data 获取支持市场的报价；
- 只从内置、经过许可复核的官方 RSS/Atom 来源获取有限资讯；
- 可显式选择 BYOK 云端顾问；OpenAI 可选设置 HTTP 或 HTTPS API 根地址，留空使用官方 HTTPS 默认地址；HTTP 不加密 API Key 与分析数据，核心本地分析不要求启用云端 Provider。

云端顾问只接收白名单内的脱敏聚合证据，不发送资产、账户或机构名称、金融账号、证券代码、逐账户余额、转账明细、备注、本地路径或凭据。它默认关闭，不自动切换 Provider，也不把无效响应保存为报告。使用自定义 OpenAI API 根地址时，API Key 与这些脱敏数据会发送到用户指定的主机，Prism 不验证该服务是否由 OpenAI 运营；实际处理受该地址对应服务当时的条款约束。

更完整的功能、使用顺序和限制见 [产品能力说明](docs/PRODUCT_CAPABILITIES.md)。

## 明确不做

Prism 不提供：

- 银行、电子钱包或券商账号直连与自动同步；
- 自动交易、调仓执行或具体证券买卖建议；
- 市场走势、收益或风险保证；
- 税务计算、报税或法律意见；
- 家庭账本、多用户权限或云端协作；
- 应用退出后的常驻后台调度保证；
- 对缺失、过期或无法验证的数据进行静默推断。

## 技术概览

Prism 是一个 macOS 26+ SwiftPM 可执行项目：

```text
Prism
├── executable target: Prism
└── test target: PrismTests
```

界面使用 SwiftUI，持久化基于 SQLite，并使用 ServiceManagement 与
UserNotifications 等系统框架。项目没有第三方 Swift Package 依赖。

### 所有者开发参考

> [!CAUTION]
> 以下命令只记录仓库所有者的开发与验证工作流，不是面向公众的安装说明，也不构成任何许可授权。

环境要求：

- Apple Silicon Mac（arm64）
- macOS 26 或更高版本
- Xcode 26 或兼容的 Swift 6.2+ 工具链

```bash
./script/build_and_run.sh
swift test
swift test -c release --no-parallel
./script/run_performance_gates.sh
git diff --check
```

完整运行、打包、数据隔离和 Release 验证流程见
[所有者开发指南](docs/OWNER_DEVELOPMENT.md)，测试矩阵见
[测试与发布门禁](docs/TESTING.md)。

## 文档导航

| 文档 | 内容 |
| --- | --- |
| [CONTEXT.md](CONTEXT.md) | 领域术语与统一语言 |
| [产品能力说明](docs/PRODUCT_CAPABILITIES.md) | 完整功能、使用顺序与产品边界 |
| [所有者开发指南](docs/OWNER_DEVELOPMENT.md) | 本地运行、打包、数据隔离与仓库维护 |
| [分析公式](docs/ANALYSIS_FORMULAS.md) | 财务指标、收益、风险与压力测试口径 |
| [数据来源许可](docs/DATA_PROVIDER_LICENSES.md) | 行情与汇率 Provider 边界 |
| [资讯来源合规](docs/compliance/intelligence-sources.md) | 官方资讯目录与许可状态 |
| [隐私政策草案](docs/legal/PRIVACY.md) | 本地数据、外部请求、保留与删除 |
| [测试与发布门禁](docs/TESTING.md) | 自动化、性能门禁与历史验证证据 |
| [Developer ID 发行手册](docs/release/developer-id-runbook.md) | 签名、公证与干净 Mac 验收 |

## 反馈、安全与治理

公开 Issues 只接收可复现错误、兼容性问题和不含敏感数据的一般支持问题。提交前请阅读 [维护与反馈政策](CONTRIBUTING.md)；安全问题必须按 [安全政策](SECURITY.md) 使用 GitHub 私密漏洞报告。

仓库不接受外部 Pull Request、功能请求或代码贡献。公开仓库的 `master` ruleset 强制 PR、`arm64-release`、squash-only 与线性历史，并禁止 force-push 和删除。只读 Release 验证工作流不上传 artifact，不创建或移动 tag，也不创建、更新或上传 GitHub Release。

## 许可

Copyright © 2026 wadesheng. All rights reserved.

本仓库源码与文档仅公开可见，不是开源软件。除 GitHub 服务条款要求或适用法律无法排除的权利外，不授予使用、复制、修改、合并、发布、分发、再许可、销售或创建衍生作品的许可。请以 [LICENSE](LICENSE) 原文为准。

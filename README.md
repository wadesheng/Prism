# Prism

Prism 是一款面向 macOS 的本地优先个人财务分析、持仓情报与投资决策支持工具。

项目使用原生 SwiftUI 与 SwiftPM，财务账本、行情缓存和持仓情报分别使用独立的本地加密存储。

## 已实现能力

- 手工记录存款、股票、基金、理财、债券、不动产等资产，以及负债、估值和交易历史；
- 多币种汇总、数据质量、盈亏、收益、风险、压力测试、资产配置与目标计划分析；
- 从经过许可复核的官方 RSS/Atom 来源获取资讯，并按当前持仓类别、币种和宏观主题建立确定性关系；
- 生成每日事实简报，保留来源、原始链接、许可说明和“为什么与你有关”的证据；
- 可选连接仅限本机回环地址的 Ollama，生成通过引用与投资建议守卫的本地解释；失败时不会切换云端；
- 官方/自定义来源、Ollama、保留期与独立资讯缓存管理。

Prism 永远不提供银行或券商直连、自动交易、具体证券推荐、税务申报或家庭多成员协作。

## 隐私与数据边界

- 财务账本：`Application Support/Prism/prism.sqlite3`，本地加密 SQLite；
- 行情缓存：`Application Support/Prism/market-cache.enc`，独立密钥；
- 资讯缓存：`Application Support/Prism/intelligence-cache.enc`，独立密钥与 ChaChaPoly；
- 密钥保存在 macOS 钥匙串；产品不包含 OpenAI 或其他云端 AI 回退。

数据来源许可记录见 [行情来源](docs/DATA_PROVIDER_LICENSES.md) 与 [资讯来源](docs/compliance/intelligence-sources.md)。

## 开发环境

- macOS 15+
- Swift 6.2+
- Xcode 26+

## 验证

```bash
swift test
swift build -c release
```

## 运行

```bash
./script/build_and_run.sh
./script/build_and_run.sh --verify
```

详细产品需求见 [Prism 个人财务决策系统需求设计](docs/superpowers/specs/2026-07-10-prism-personal-finance-design.md)。Phase D 发布状态见 [持仓情报商业发布门禁](docs/release/phase-d-intelligence-gate.md)。

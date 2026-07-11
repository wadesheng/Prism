# Prism

Prism 是一款面向 macOS 的本地优先个人财务分析、持仓情报与投资决策支持工具。

项目使用原生 SwiftUI 与 SwiftPM，财务账本、行情缓存和持仓情报分别使用独立的本地加密存储。

## 已实现能力

- 手工记录存款、股票、基金、理财、债券、不动产等资产，以及负债、估值和交易历史；
- 多币种汇总、数据质量、盈亏、收益、风险、压力测试、资产配置与目标计划分析；
- 从经过许可复核的官方 RSS/Atom 来源获取资讯，并按当前持仓类别、币种和宏观主题建立确定性关系；
- 生成每日事实简报，保留来源、原始链接、许可说明和“为什么与你有关”的证据；
- 可选连接仅限本机回环地址的 Ollama，生成通过引用与投资建议守卫的本地解释；失败时不会切换云端；
- 创建带独立口令的 `.prismbackup` 加密账本备份，恢复前显示内容摘要并以单次本地修订原子替换；
- 官方/自定义来源、Ollama、保留期与独立资讯缓存管理。

Prism 永远不提供银行或券商直连、自动交易、具体证券推荐、税务申报或家庭多成员协作。

## 隐私与数据边界

- 财务账本：`Application Support/Prism/prism.sqlite3`，本地加密 SQLite；
- 行情缓存：`Application Support/Prism/market-cache.enc`，独立密钥；
- 资讯缓存：`Application Support/Prism/intelligence-cache.enc`，独立密钥与 ChaChaPoly；
- 正式签名发行包的密钥保存在 macOS Data Protection Keychain 且不通过 iCloud 同步；产品不包含 OpenAI 或其他云端 AI 回退。

数据来源许可记录见 [行情来源](docs/DATA_PROVIDER_LICENSES.md) 与 [资讯来源](docs/compliance/intelligence-sources.md)。

## 加密备份

在“设置 → 数据”中创建或恢复 `.prismbackup`。备份包含完整财务账本、汇率和分析输入，不包含可重建的行情/资讯缓存、Provider API Key 或应用偏好。口令至少 12 个 UTF-8 字节；Prism 不保存口令，遗失后无法恢复。恢复会先验证并显示摘要，只有再次确认后才创建一个新的本地账本修订。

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

## 本地发行包验证

```bash
./script/generate_app_icon.sh
./script/package_release.sh --local
./script/verify_release_bundle.sh --local dist/release/Prism.app
./script/build_and_run.sh --release
```

`--local` 生成带版本、图标和 Hardened Runtime 的 ad-hoc 签名包。为避免无 provisioning profile 的构建阻塞或误用正式数据，它把账本与缓存隔离到 `Application Support/Prism Development`，并使用仅供开发验证的 owner-only 本地密钥文件；它不能对外分发，也不能替代真实 Data Protection Keychain 验收。Developer ID 签名、公证和干净 Mac 验收流程见 [发行手册](docs/release/developer-id-runbook.md)。隐私政策与 EULA 草案位于 [docs/legal](docs/legal)，正式发布前仍需发行方法律审阅。

详细产品需求见 [Prism 个人财务决策系统需求设计](docs/superpowers/specs/2026-07-10-prism-personal-finance-design.md)。Phase D 发布状态见 [持仓情报商业发布门禁](docs/release/phase-d-intelligence-gate.md)。

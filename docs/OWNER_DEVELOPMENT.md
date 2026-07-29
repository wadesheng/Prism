# Prism 所有者开发指南

本文记录 `@wadesheng` 维护 Prism 时使用的本地运行、打包、数据隔离和 GitHub 验证流程。

> [!CAUTION]
> 这些命令是仓库所有者的维护参考，不是面向公众的安装或使用说明，也不构成任何许可授权。许可边界以根目录 [LICENSE](../LICENSE) 为准。

## 环境要求

- Apple Silicon Mac（arm64）
- macOS 26 或更高版本
- Xcode 26 或兼容的 Swift 6.2+ 工具链
- 已接受 Xcode License，且 `swift --version` 可用

## 开发运行

```bash
./script/build_and_run.sh
```

脚本会停止旧的 Prism 进程、执行 SwiftPM Debug 构建、组装
`dist/Prism.app`，再以前台 macOS 应用方式启动。不要用 `swift run Prism`
作为日常 GUI 启动方式，否则可能缺少完整应用包元数据、Dock 激活和文件类型注册。

常用模式：

```bash
./script/build_and_run.sh --verify        # 构建、启动并确认只有一个 Prism 进程
./script/build_and_run.sh --debug         # 使用 LLDB 启动
./script/build_and_run.sh --logs          # 启动后查看进程日志
./script/build_and_run.sh --telemetry     # 查看 Prism 子系统遥测
./script/build_and_run.sh --seed-analysis # 载入完整分析开发样例
./script/build_and_run.sh --scenario stale # 载入指定发布验收场景
```

五场景发布验收使用 `empty`、`partial`、`complete`、`stale` 和
`cloud-unavailable`；另有 `monthly-review` 用于可重复的月度复核计时。
详细检查边界见 [TESTING.md](TESTING.md)。

Codex 工作区通过 `.codex/environments/environment.toml` 将 Run 操作连接到同一脚本。

## 本机个人 Release

不向其他人分发时，不需要 Apple Developer Program、Developer ID 或公证：

```bash
./script/package_release.sh --local
./script/verify_release_bundle.sh --local dist/release/Prism.app
open dist/release/Prism.app
```

产物位于：

- `dist/release/Prism.app`
- `dist/release/Prism-<版本>-<构建号>.zip`

只有修改 `Distribution/Artwork/PrismAppIcon.svg` 后才需要先运行
`./script/generate_app_icon.sh` 重新生成图标。

可以在 Finder 中把 `Prism.app` 拖入“应用程序”目录。更新代码前先创建
`.prismbackup`，重新运行以上命令，再替换旧应用；只替换应用包不会主动删除账本。

`--local` 产物使用 ad-hoc 签名和 Hardened Runtime，只适合所有者在生成它的 Mac
上使用，不适合上传给其他人。

## 构建数据隔离

| 构建 | Application Support 目录 | 用途 |
| --- | --- | --- |
| Debug / E2E | `Prism Development` | 日常开发、样例与视觉验收 |
| 本机 Release | `Prism Local` | 所有者日常使用 |
| Developer ID | `Prism` | 未来正式发行 |

三种构建不自动互相迁移。切换构建类型前应先创建加密备份。

本机 Release 的主要文件：

| 数据 | 路径 | 说明 |
| --- | --- | --- |
| 主数据库 | `~/Library/Application Support/Prism Local/prism.sqlite3` | 财务账本、存储密钥、Provider API Key 与顾问 epoch 状态 |
| 行情缓存 | `~/Library/Application Support/Prism Local/market-cache.enc` | 认证加密格式；密钥在主数据库 |
| 资讯缓存 | `~/Library/Application Support/Prism Local/intelligence-cache.enc` | ChaChaPoly 格式；密钥在主数据库 |
| 顾问历史 | `~/Library/Application Support/Prism Local/advisor-history.enc` | 逐记录 ChaChaPoly；密钥与 epoch 状态在主数据库 |
| 本地诊断 | `~/Library/Application Support/Prism Local/diagnostics.enc` | 最近 100 条最小化事件；密钥在主数据库 |

Prism 运行时不读取或写入 macOS Keychain。密钥与密文位于同一 Application
Support 数据空间，因此认证加密可检测错误密钥、篡改和格式损坏，但不是独立的
静态数据保密边界。应依赖 macOS 用户账户、磁盘加密、owner-only 文件权限和
加密备份保护整个数据目录；整体复制或回滚该目录也可能同时回滚报告与 epoch
状态。

## 编译与验证

`Package.swift` 定义一个 macOS 26+ 可执行产品：

```text
Prism
├── executable target: Prism
└── test target: PrismTests
```

依赖均为系统框架或系统库：SwiftUI、SQLite、ServiceManagement 和
UserNotifications；没有第三方 Swift Package 依赖。

基础命令：

```bash
swift build
swift test
swift build -c release --arch arm64
```

正式合入与发行前：

```bash
swift test -c release --no-parallel
./script/run_performance_gates.sh
git diff --check
```

当前容量与性能门包含 100 个 Institution、500 个 Account、10,000 条 Transfer、
10,000 项资产分析输入、20 年月末财务基线、1,000 个现金事项的 90 天展开、
100 年长期投影、1,000 份长期投影和 5,000 份顾问报告历史。

更完整的专项门禁、Sanitizer、性能基线和历史证据见 [TESTING.md](TESTING.md)。

## 打包模式

| 目标 | 命令 | 适用范围 |
| --- | --- | --- |
| 所有者本机使用 | `./script/package_release.sh --local` | ad-hoc 签名，不需要开发者证书 |
| Developer ID 签名检查 | `./script/package_release.sh --sign "$IDENTITY" "$PROVISIONING_PROFILE"` | 尚未公证，不应对外发布 |
| 签名并公证 | `./script/package_release.sh --notarize "$IDENTITY" "$PROVISIONING_PROFILE" "$NOTARY_PROFILE"` | 仍需干净 Mac 验收 |

所有模式都会：

1. 读取 `Distribution/Info.plist` 中的版本和构建号；
2. 以 Release + arm64 编译；
3. 组装标准 `Prism.app`、图标和 `.prismbackup` 文件类型声明；
4. 启用 Hardened Runtime 并完成对应签名；
5. 校验包结构、架构、权限、签名与 entitlement；
6. 生成带版本号的 ZIP。

准备向其他 Mac 或其他用户分发时，必须按
[Developer ID 发行手册](release/developer-id-runbook.md) 完成签名、公证、
stapling、Gatekeeper 和干净 Mac 验收。

## 所有者日常更新

1. 在“设置 → 数据”创建新的 `.prismbackup`；
2. 更新 `Distribution/Info.plist` 的 `CFBundleShortVersionString` 和 `CFBundleVersion`；
3. 运行 `swift test -c release --no-parallel`；
4. 运行 `./script/package_release.sh --local`；
5. 运行 `./script/verify_release_bundle.sh --local dist/release/Prism.app`；
6. 启动新包并检查账本打开、备份创建/恢复预览、行情/资讯降级和所用云端 Provider；
7. 用新 `Prism.app` 替换“应用程序”目录中的旧版本，并保留 ZIP 作为版本归档。

## GitHub CI 与 Release 验证

以 `master` 为目标的所有者 Pull Request 和 `master` push 会运行 CI：

- `arm64-release`：在 macOS runner 上执行串行 Release 测试，并检查 arm64 构建；
- `master-pr-association`：在 `master` push 后审计提交是否关联已合并 PR。

公开仓库的 `master` ruleset 强制 Pull Request、`arm64-release`、
squash-only 和线性历史，并禁止 force-push 和删除。

`.github/workflows/release.yml` 支持从 `master` 手工触发
`workflow_dispatch`：

- 输入版本必须与 `Distribution/Info.plist` 一致，且不带 `v`；
- 要求目标提交已有成功的 `master` CI；
- 运行 GitHub 自动化与分发专项测试；
- 生成并解压校验 arm64、ad-hoc 签名的本机测试 ZIP；
- 只在 job summary 记录校验结果和 SHA-256；
- 不上传 artifact，不创建或移动 tag，也不创建、更新或上传 GitHub Release。

runner 上的临时 ZIP 会随 job 结束删除。完整远端历史证据见 [TESTING.md](TESTING.md)。

## 仓库维护边界

远端默认主分支是 `master`，日常开发不得直接 push `master`。所有者从最新
`master` 创建短生命周期分支，并通过 Pull Request 合入。

公开 Issues 只接收错误、兼容性和不含敏感数据的一般支持问题。仓库不接受外部
Pull Request、补丁、功能实现、路线图提案、任务认领或共同维护请求。安全问题
必须按 [SECURITY.md](../SECURITY.md) 使用 GitHub 私密漏洞报告。

完整流程与 PR 证据要求见 [CONTRIBUTING.md](../CONTRIBUTING.md)。

# Prism Release CI 门禁设计

日期：2026-07-13
状态：已获用户口头确认，待书面审阅

## 1. 背景与目标

Prism 的 `master` CI 已在提交 `665cc068` 上完整通过 arm64 Release 测试、编译和 PR 关联审计。随后手动 Release workflow 两次执行 967 项测试时，均只有 `EncryptedSQLiteLedgerRepositoryTests` 的同一并发首次打开用例在 GitHub Release runner 上偶发 `corruptState`；其余 966 项通过，且本地全量测试和同一提交的 `master` CI 均成功。两次失败都发生在打包前，因此没有创建 tag、Release、artifact 或 ZIP。

本设计让 Release workflow 复用同一 `master SHA` 已成功的 CI 结果，避免在发布流程中重复整套容易受 runner 时序影响的测试，同时继续执行发布专用合约测试、arm64 打包和完整产物校验。目标是在不降低 `master` 测试门槛的前提下，使手动内部发布流程可靠、可审计且 fail-closed。

## 2. CI 门禁

Release job 在版本、tag 和 Release 唯一性检查完成后，必须查询 GitHub Actions：

1. 工作流必须是 `.github/workflows/ci.yml`。
2. 事件必须是 `push`。
3. 分支必须是 `master`。
4. `head_sha` 必须与 Release workflow 实际检出的 `MASTER_SHA` 完全一致。
5. run 状态必须为 `completed`，结论必须为 `success`。

找不到完全匹配的成功 run、API 调用失败、返回字段缺失或 SHA 不一致时，Release 必须在测试、打包、tag 和 Release 创建之前失败。不得接受其他提交、Pull Request run、手工 run、正在运行或失败的 run。

Release job 增加最小权限 `actions: read`，继续保留创建 tag 和 Release 所需的 `contents: write`。其他 workflow 权限不变。

## 3. 发布专用验证

Release workflow 不再重复执行全部 967 项产品测试。成功通过 CI 门禁后，只运行与发布流程直接相关的测试：

- `GitHubAutomationArchitectureTests`：验证 workflow 权限、步骤顺序、认证、fail-closed 状态机和供应链约束。
- `DistributionArchitectureTests`：验证 arm64-only、动态版本归档、签名和分发脚本契约。

发布专用测试继续使用 Release 配置和串行模式。测试后仍必须执行：

1. `script/package_release.sh --local` 构建 arm64 ad-hoc 应用和版本化 ZIP。
2. 解压 ZIP 并运行 `verify_release_bundle.sh --local`。
3. 使用 `lipo`、`codesign` 和归档结构检查验证唯一 arm64 应用、严格签名和安全 ZIP 内容。
4. 先上传 Actions artifact，再创建 GitHub tag 和 prerelease。
5. 通过认证 GitHub API 复核 tag SHA、Release 状态和附件。

## 4. 错误处理与一致性

- CI 门禁失败时不运行发布专用测试，不打包，不创建 tag 或 Release。
- 发布专用测试或产物验证失败时不创建 tag 或 Release。
- tag 或 Release 已存在时继续 fail-closed，不覆盖、不移动、不删除历史。
- 创建 Release 后仍以认证 API 验证 tag 精确指向已通过 CI 的 `MASTER_SHA`。
- workflow 输出成功 CI run 的 ID 和 URL，便于发布审计；不得输出 token 或请求认证头。
- 现有 `persist-credentials: false` 保持不变，所有私有仓库查询继续使用 `GH_TOKEN` 认证 API。

## 5. 测试策略

结构化 source-contract 和 mutation 测试必须锁定：

- Release job 具有 `actions: read` 和 `contents: write`，没有无关写权限。
- CI 查询精确绑定 `ci.yml`、`push`、`master`、`MASTER_SHA`、`completed` 和 `success`。
- 删除 SHA 条件、放宽成功结论、接受 PR run 或移除 `GH_TOKEN` 时契约失败。
- Release 只运行两个发布专用测试套件，不再包含无过滤的全量 `swift test -c release`。
- CI 门禁位于任何发布专用测试、打包、上传和创建 Release 之前。

本地验收继续要求完整 `swift test -c release --no-parallel` 通过；远端 Release 不重复该全量测试，而是复用同一 SHA 的成功 `master` CI。

## 6. 远端验收

设计合入后：

1. 确认修复提交对应的 `master` CI 成功。
2. 重新触发 `v0.1.0` 内部 prerelease。
3. 验证 Release workflow 记录并复用同一 SHA 的成功 CI run。
4. 验证 `Prism-0.1.0-1.zip`、arm64-only、ad-hoc 签名、无 AppleDouble 和安全归档结构。
5. 验证 `v0.1.0` tag 精确指向通过 CI 的 master SHA，Release 为非 draft 的 prerelease。
6. 再次触发同一版本，验证 metadata 阶段安全失败且原 tag、Release 和附件不变。

## 7. 非目标

- 不跳过、禁用或修改失败的 SQLite 产品测试；它仍保留在本地全量测试和 `master` CI 中。
- 不把 Release workflow 的专项测试描述为全量测试。
- 不手动创建或移动 `v0.1.0` tag。
- 不降低 arm64、签名、ZIP、版本、tag 或 Release 的现有校验。
- 不引入第三方 Action、Developer ID、notarization 或新的 secret。

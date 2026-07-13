# Prism 贡献指南

## 分支与 Pull Request

远端默认主分支是 `master`，日常开发不得直接 push `master`。请从最新的 `master` 创建 `feature/*`、`bugfix/*`、`docs/*`、`chore/*` 或 `codex/*` 分支。工作分支可直接 push 到远端，并发起以 `master` 为 base 的 Pull Request。

仓库采用 squash-only 合并；一个 Pull Request 在 `master` 上形成一个经整理的提交。合并前请保持范围单一，并在 PR 中写明：

- 变更范围与明确不在本次处理的内容；
- 测试和验证证据，本地至少运行 `swift test`，并按改动风险运行 `swift test -c release`、打包或其他专项门禁；
- 隐私与数据边界影响，确认没有提交密钥、凭据或真实财务数据；
- 数据迁移、向后兼容或无需迁移的理由；
- 相关文档是否同步。

本仓库当前是 Private + GitHub Free，GitHub 无法在服务端阻止有写权限者直接 push `master`；`master-pr-association` 只提供事后失败告警，不会撤销或回滚提交。该组合不支持在私有仓库启用 protected branches 或 rulesets。PR-only 是团队约定；发现告警时应停止后续发布，调查提交来源并通过 Pull Request 补齐审查记录。

## CI

CI 在以 `master` 为目标的 Pull Request、`master` push 和手工 `workflow_dispatch` 时运行。稳定 job 名如下：

- `arm64-release`：在 macOS runner 上执行 Release 测试，并构建、检查 arm64 可执行文件；
- `master-pr-association`：仅审计 `master` push 是否关联已合并 Pull Request。

提交 PR 前请先在本地完成适合改动风险的验证。GitHub Actions 是复核层，不代替本地测试，也不提供服务器端分支保护。

## 内部 Release

Release 只能从 GitHub Actions 手工触发 `workflow_dispatch`，并固定从 `master` 检出。工作流输入为 `version`、`release_notes` 和 `prerelease`。准备版本时先通过 Pull Request 更新 `Distribution/Info.plist` 的版本与构建号并合入 `master`，再触发工作流。`version` 输入使用不带 `v` 的版本号，且必须与 `CFBundleShortVersionString` 一致；`release_notes` 是可选内部说明，`prerelease` 明确控制预发布状态。工作流据此创建 `v<version>` tag 和 arm64 ad-hoc 内部 ZIP。

该产物仅供内部测试，既不是 Developer ID 签名或公证产物，也不得表述为商业发行。重复的 version、tag 或 Release 会在 metadata 阶段 fail-closed，不覆盖既有对象。若创建过程中可能部分失败，必须人工核对远端 tag、Release 状态和附件；调查完成前不得移动 tag，也不要假设工作流会自动清理或恢复。

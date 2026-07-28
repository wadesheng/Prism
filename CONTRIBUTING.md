# Prism 维护与反馈政策

Prism 是由 `@wadesheng` 单独设计、开发和维护的个人项目。源码公开可见，但
不是开源软件；许可边界见 [LICENSE](LICENSE)。

## 不接受外部贡献

本仓库不接受外部 Pull Request、补丁、功能实现、路线图提案、任务认领或共同
维护请求。Pull Request 仅向仓库协作者开放，仓库不添加其他协作者。请不要先
实现代码再要求合入；提交 Issue 不代表功能会进入路线图。

公开 Issues 只用于：

- 可复现的错误报告；
- 使用与兼容性问题；
- 不包含敏感数据的一般支持问题。

功能请求与路线图提案不在受理范围。安全问题不得公开提交，必须按照
[SECURITY.md](SECURITY.md) 使用 GitHub 私密漏洞报告。

## 所有者开发流程

远端默认主分支是 `master`，日常开发不得直接 push `master`。所有者从最新
`master` 创建短生命周期工作分支，工作分支可直接 push 到远端，并发起以
`master` 为 base 的 Pull Request。

`master` ruleset 强制：

- 必须通过 Pull Request 合入；
- 必须通过 `arm64-release`；
- 不要求人工审批，因为仓库只有一位开发者且不能审批自己的 Pull Request；
- 只允许 squash merge，并保持线性历史；
- 禁止 force-push 和删除 `master`。

合并后自动删除工作分支。`master-pr-association` 在 `master` push 后继续检查
提交是否关联已合并 Pull Request，作为 ruleset 之外的纵深审计。

每个所有者 Pull Request 应保持范围单一，并说明：

- 变更范围与明确不在本次处理的内容；
- 实际测试和验证证据；
- 隐私、权限、外发数据与供应链影响；
- 数据迁移、向后兼容和回滚边界；
- 同步更新的文档。

## CI

CI 在以 `master` 为目标的所有者 Pull Request、`master` push 和手工
`workflow_dispatch` 时运行：

- `arm64-release`：在 macOS runner 上执行串行 Release 测试，并构建、检查
  arm64 可执行文件；
- `master-pr-association`：在 `master` push 后审计 PR 关联。

GitHub Actions 的默认 `GITHUB_TOKEN` 保持只读。外部 fork 工作流一律需要
所有者批准；由于本仓库不接受外部贡献，默认不批准。

## 仅验证的 Release 工作流

`.github/workflows/release.yml` 只支持手工 `workflow_dispatch`，并固定检出
`master`。唯一输入 `version` 必须与 `Distribution/Info.plist` 的
`CFBundleShortVersionString` 一致。

工作流要求待验证 SHA 已有成功的 `master` CI，然后运行发布专项测试、创建
本机 ad-hoc arm64 ZIP、解压并校验签名、架构与包结构。工作流采用只读权限，
不上传 artifact、不创建或移动 tag，也不创建、更新或上传 GitHub Release。

公开二进制发布只有在 Developer ID 签名、Apple notarization、正式 EULA 和
发行验收全部完成后，才会通过独立决策重新启用。

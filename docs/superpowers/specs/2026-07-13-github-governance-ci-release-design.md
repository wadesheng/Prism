# Prism GitHub 仓库治理、CI 与 Release 设计

日期：2026-07-13
状态：已获用户口头确认，待书面审阅

## 1. 目标

本设计为 `wadesheng/Prism` 建立三项能力：

1. 远端以 `master` 为默认主分支，日常功能和缺陷修复通过独立分支直接推送，并以 Pull Request 合入 `master`。
2. Pull Request 和 `master` 更新后在 GitHub 托管的 Apple Silicon macOS runner 上自动编译和测试。
3. 发行负责人从 GitHub Actions 手动输入版本号后，自动验证、生成 arm64 内部测试包、创建版本 tag 和 GitHub Release。

仓库继续保持 Private + GitHub Free。该套餐不支持对私有仓库启用 protected branches 或 rulesets，因此“`master` 只允许 PR 合入”只能作为仓库约定、模板和事后 CI 检查，无法在 GitHub 服务端阻止管理员或具有写权限的成员直接 push。任何文档和验收结果都不得把这一约定描述为强制分支保护。

## 2. 当前状态

- 本地完整产品树位于 `master`，当前基线提交为 `7cb0fd6`。
- GitHub 远端仓库为 Private，默认分支和唯一远端分支是 `main`。
- 当前账户具有仓库 admin 权限，GitHub Actions 已启用。
- Actions 默认 `GITHUB_TOKEN` 权限为只读，不能审批 Pull Request。
- 仓库没有 `.github` 工作流。
- `script/package_release.sh --local` 会生成并校验 arm64 ad-hoc `.app`，但当前不会生成 ZIP，且归档名称固定为 `Prism-0.1.0-1.zip`。

## 3. 仓库治理

### 3.1 默认分支迁移

实施顺序必须避免远端失去可用默认分支：

1. 将本地 `master` 推送为远端 `master`。
2. 验证远端 `master` 的提交与本地 HEAD 完全一致。
3. 把 GitHub 默认分支切换为 `master`。
4. 验证 Actions、克隆地址和 Pull Request 默认目标均指向 `master`。
5. 确认 `main` 没有 `master` 之外需要保留的提交后删除远端 `main`，消除双主分支歧义。

如果第 2～4 步任一失败，保留 `main`，停止删除操作并报告实际远端状态。

### 3.2 合并策略

- 启用 squash merge，关闭 merge commit 和 rebase merge，使 `master` 历史保持单提交式 PR 交付。
- 开启合并后自动删除 head branch。
- `feature/*`、`bugfix/*`、`docs/*`、`chore/*` 和 `codex/*` 分支不设置推送限制，可以直接 push。
- 添加贡献说明和 Pull Request 模板，明确禁止日常直接 push `master`，要求 PR 描述变更范围与验证证据。
- 不配置虚假的本地 hook 作为安全控制；本地 hook 无法随 clone 强制分发，也不能替代服务端保护。

### 3.3 非 PR push 检查

`master` 每次更新都会运行 CI。工作流使用 GitHub API 查询触发提交是否关联已合并、目标为 `master` 的 Pull Request：

- 符合时继续构建。
- 不符合时将检查标记为失败并输出明确治理告警，但仍允许后续编译步骤运行，以保留代码健康证据。
- 该检查是事后检测，不会撤销提交，也不构成分支保护。

## 4. CI 设计

新增 `.github/workflows/ci.yml`，触发条件为：

- `pull_request`，目标分支为 `master`。
- `push`，目标分支为 `master`。
- `workflow_dispatch`，用于管理员手工复跑。

工作流使用 GitHub 官方 arm64 macOS runner；Private 仓库会消耗账户的 macOS Actions 分钟。Job 使用唯一稳定名称，便于未来升级 GitHub Pro 后直接设为 required status check。

主要步骤：

1. 以只读权限检出当前提交。
2. 输出 Swift、macOS 和 CPU 架构信息。
3. 执行 `swift test -c release`。
4. 执行 `swift build -c release --arch arm64`。
5. 使用 `file` 和 `lipo -archs` 断言产物只有 arm64。
6. 对 `master` push 执行非 PR push 检查，并在 Job 总结中记录结果。

CI 不读取 OpenAI API Key、财务数据、Developer ID 证书或本机 Keychain。默认工作流权限维持 `contents: read`；仅非 PR push 检查按需使用 `pull-requests: read`。

并发策略按工作流和 ref 分组：同一 PR 的旧运行可取消，`master` 上已开始的运行不取消，确保每次合入保留最终结果。

## 5. Release 设计

新增 `.github/workflows/release.yml`，仅支持 `workflow_dispatch`。输入为：

- `version`：不带 `v` 的 SemVer，例如 `0.1.0`。
- `release_notes`：可选发布说明；为空时使用自动生成的 GitHub Release notes。
- `prerelease`：布尔值，决定是否标记为预发布。

### 5.1 发布前验证

Release Job 始终显式检出远端 `master`，不信任操作界面选择的其他 ref，并执行以下 fail-closed 检查：

1. `version` 必须符合受限 SemVer 格式，不接受 shell 元字符、空白或 `v` 前缀。
2. `Distribution/Info.plist` 的 `CFBundleShortVersionString` 必须与输入版本完全一致。
3. `CFBundleVersion` 必须是正整数。
4. `v<version>` tag 和同名 GitHub Release 必须都不存在。
5. `swift test -c release` 必须通过。
6. arm64 Release 构建、bundle 校验、严格 codesign 校验和 ZIP 内容校验必须通过。

版本更新必须先通过普通 Pull Request 修改 `Info.plist` 并合入 `master`；Release 工作流不会临时改写源码版本。

### 5.2 产物与发布

调整 `script/package_release.sh --local`：

- 从经过校验的 `Distribution/Info.plist` 读取短版本与 build number。
- 本地模式也生成 `Prism-<version>-<build>.zip`。
- 保持 arm64-only、Hardened Runtime 和 ad-hoc 签名验证。
- 不引入 Developer ID、notarization 或外部 secret。

工作流把 ZIP 先作为当次 Actions artifact 保存。只有全部验证通过后，才以 `GITHUB_SHA` 为明确目标创建 `v<version>` tag 和同名 GitHub Release，并附加 ZIP。Release 描述固定包含醒目标记：该附件是 ad-hoc 内部测试包，未经过 Developer ID 签名和 Apple notarization，不得作为公开商业发行包。

Release Job 的权限最小化为 `contents: write`。其他工作流维持只读。tag 或 Release 已存在时不覆盖、不移动 tag、不删除历史，工作流直接失败并要求发行负责人选择新版本或人工调查。

## 6. Action 供应链与安全

- 只使用 GitHub 官方 Action；第三方 Action 不进入首版。
- Action 引用固定到经过核对的完整 commit SHA，并在注释中标注对应版本，减少浮动 tag 供应链风险。
- Shell 步骤启用严格错误处理，用户输入通过环境变量传递并单独验证，不拼接为可执行命令。
- 不使用 `pull_request_target`，避免来自 PR 的不受信代码获得写权限。
- Release 写权限只存在于手工工作流，且只在所有测试和产物验证通过后使用。

## 7. 错误处理与恢复

- CI 失败不会修改仓库状态，开发者在原分支修复后重新 push。
- 默认分支迁移失败时保留 `main`，不执行删除。
- 打包失败时不创建 tag 或 Release。
- Release 创建失败时保留 Actions artifact 和日志用于诊断；不得自动删除或重建既有 tag。
- 若 GitHub 在创建 Release 时已创建 tag 但附件上传失败，工作流报告部分完成状态，发行负责人必须人工确认后补传附件或删除未发布 Release；自动重试不得移动 tag。
- 所有 GitHub API 写操作完成后再以只读 API 复核实际状态。

## 8. 验证与验收

本地静态与脚本验证：

- YAML 可解析，工作流权限、触发器、runner 和并发设置符合设计。
- Release 版本验证覆盖合法版本、非法字符、版本不一致、重复 tag 和重复 Release。
- `package_release.sh --local` 生成动态命名 ZIP，包内 executable 仅 arm64，签名和 bundle 校验通过。

远端验收：

1. `master` 成为默认分支，`main` 在确认无独有提交后删除。
2. 配置分支可以直接 push，并能向 `master` 创建 PR。
3. PR CI 成功后通过 squash merge 合入。
4. 合入触发 `master` CI，Release 测试和 arm64 编译通过。
5. 手工 Release 输入当前版本后创建唯一 `v<version>` tag、GitHub Release 和 ZIP 附件。
6. 重复执行同一版本安全失败，不覆盖 tag 或 Release。
7. 仓库设置和文档明确记录：Private + GitHub Free 无法强制 PR-only。

## 9. 明确非目标

- 不升级 GitHub 套餐，不把仓库改为 Public。
- 不宣称已经启用强制分支保护。
- 不在首版配置 Developer ID、notarization、stapling 或公开商业分发。
- 不自动递增版本，不根据 commit message 猜测版本。
- 不引入 Release Please、semantic-release 或第三方发布 Action。
- 不允许 Release 工作流发送或读取任何用户财务信息和 OpenAI 凭据。

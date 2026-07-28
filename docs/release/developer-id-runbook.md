# Prism Developer ID 发行手册

本手册面向发行负责人。普通开发运行不需要 Developer ID 或公证；只有准备向其他 Mac 分发时才执行真实签名流程。

当前 OpenAI BYOK 云端顾问版本仍是个人 Beta MVP，不是已完成商业发行验收的版本。截图按用户决定暂缓；法律审阅、OpenAI 当日数据边界、Developer ID、公证、stapling 和干净 Mac 验收完成前不得对外发布。

## 1. 三种产物状态

| 状态 | 命令 | 可否对外发布 |
| --- | --- | --- |
| 本地结构验证 | `./script/package_release.sh --local` | 否；ad-hoc 签名，仅用于验证包结构和 Hardened Runtime |
| Developer ID 已签名 | `./script/package_release.sh --sign "$IDENTITY" "$PROVISIONING_PROFILE"` | 否；尚无公证 ticket |
| 已签名并公证 | `./script/package_release.sh --notarize "$IDENTITY" "$PROVISIONING_PROFILE" "$NOTARY_PROFILE"` | 仍需干净 Mac 验收后才可发布 |

所有产物位于 `dist/release/`，主二进制仅包含 Apple Silicon `arm64`，不支持 Intel Mac。脚本不会读取或保存 Apple ID、密码、私钥或 API key。

当前 `0.1.0` 是首个商业发行格式。普通 Debug/E2E 使用 `Application Support/Prism Development`，`--local` 使用 `Application Support/Prism Local`，Developer ID 发行包使用 `Application Support/Prism`；三者不会自动互相读取或迁移。每个根目录中的 owner-only 主 SQLite 数据库保存账本，以及原 Keychain/密钥文件中的账本、行情缓存、资讯缓存、完整顾问报告历史、本地诊断密钥，Provider API Key 和顾问 epoch 状态。Prism 应用运行时不读取或写入 Keychain。AES-GCM/ChaChaPoly 仍验证完整性和格式，但密钥与密文共享同一数据空间，因此不作为独立静态数据保密或完整目录回滚检测边界。早期构建的 Keychain 项只属于历史格式；如需保留旧数据，应先使用创建该数据的旧构建完成受控导出，不得通过清空目录伪造迁移成功。

## 2. 准备签名 identity

在登录发行证书的 Keychain 环境中运行：

```bash
security find-identity -p codesigning -v
```

选择完整的 `Developer ID Application: ...` 名称并只保存在当前 shell：

```bash
read -r "IDENTITY?Developer ID Application identity: "
```

脚本会确认 identity 前缀和 Keychain 中的精确匹配；个人开发、Apple Development 或 ad-hoc identity 都会被拒绝。

## 3. 准备 Developer ID provisioning profile

在 Apple Developer 的 Certificates, Identifiers & Profiles 中为显式 App ID `com.wadesheng.Prism` 创建 Developer ID provisioning profile，并选择与发行 identity 相同团队的 Developer ID Application 证书。下载后将路径只保存在当前 shell：

```bash
read -r "PROVISIONING_PROFILE?Developer ID provisioning profile path: "
security cms -D -i "$PROVISIONING_PROFILE" -o /tmp/prism-profile.plist
/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' /tmp/prism-profile.plist
/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.team-identifier' /tmp/prism-profile.plist
/usr/libexec/PlistBuddy -c 'Print :ProvisionsAllDevices' /tmp/prism-profile.plist
plutil -extract ExpirationDate raw -o - /tmp/prism-profile.plist
plutil -extract Platform xml1 -o - /tmp/prism-profile.plist
rm /tmp/prism-profile.plist
```

结果必须对应 `com.wadesheng.Prism`，包含非空 Team ID、未来的有效期、macOS/`OSX` Platform，且 `ProvisionsAllDevices` 为 `true`。打包脚本会再次检查这些条件；签名后还会从 app 提取实际 leaf certificate，确认它逐字节匹配 profile 的一个 `DeveloperCertificates` 项。通过后脚本只保留 application/team identifier entitlement，并把 profile 复制为 `Contents/embedded.provisionprofile`。不要提交下载的 profile。

## 4. 创建 notarytool Keychain profile

本节以及签名 identity 使用的是发行人员的 Apple 开发凭据，不是 Prism 应用运行时数据；“应用不使用 Keychain”的架构约束不禁止 `codesign`、`notarytool` 或 CI 使用系统凭据存储。

Apple ID 方式应使用 app-specific password，并在终端交互读取；不要把值写进命令历史、`.env`、CI 日志或仓库：

```bash
read -r "APPLE_ID?Apple ID: "
read -r "TEAM_ID?Apple Developer Team ID: "
read -rs "APP_PASSWORD?App-specific password: "
echo
xcrun notarytool store-credentials "Prism-Notary" \
  --apple-id "$APPLE_ID" \
  --team-id "$TEAM_ID" \
  --password "$APP_PASSWORD"
unset APP_PASSWORD APPLE_ID TEAM_ID
```

验证 profile 可用性：

```bash
xcrun notarytool history --keychain-profile "Prism-Notary"
```

CI 应使用专用临时 Keychain 或 App Store Connect API key，并通过 CI secret store 注入；仓库不提供凭据文件模板。

## 5. 本地与签名验证

```bash
./script/generate_app_icon.sh
./script/package_release.sh --local
./script/verify_release_bundle.sh --local dist/release/Prism.app

./script/package_release.sh --sign "$IDENTITY" "$PROVISIONING_PROFILE"
codesign -dvvv --entitlements - --xml dist/release/Prism.app
./script/verify_release_bundle.sh --signed dist/release/Prism.app
```

签名模式会生成 `dist/release/Prism-0.1.0-1.zip`，但没有公证 ticket，不能作为最终下载文件。

2026-07-13 当前云端 MVP 已执行本地结构验证：`package_release --local` 通过；`file` 为 Mach-O 64-bit arm64，`lipo` 仅返回 `arm64`，严格 codesign 验证有效并满足 designated requirement。`build_and_run.sh --verify` 也通过，但它只验证 build、launch 与 `pgrep`，不读取日志或自动判断 fault。四项固定 succeeded 事件与未观察到 Prism 自有 fault 来自随后单独执行的一次手工 `/usr/bin/log show` 时间窗，受当时账本/配置影响；证据见 [2026-07-13 手工日志 smoke](evidence/2026-07-13-openai-advisor-mvp-log-smoke.md)。这些结果仍是 ad-hoc local 证据，不能勾选下面的 Developer ID、公证、stapling、Gatekeeper 或干净 Mac 项。

## 6. 公证、stapling 与最终归档

```bash
NOTARY_PROFILE="Prism-Notary"
./script/package_release.sh --notarize \
  "$IDENTITY" "$PROVISIONING_PROFILE" "$NOTARY_PROFILE"
./script/verify_release_bundle.sh --distribution dist/release/Prism.app
xcrun stapler validate dist/release/Prism.app
spctl -a -vv --type execute dist/release/Prism.app
```

脚本在 stapling 后重新创建 ZIP，确保最终归档包含 ticket。若提交失败，从 `notarytool` 输出复制 submission ID，并读取 Apple 的详细日志：

```bash
read -r "SUBMISSION_ID?Notary submission ID: "
xcrun notarytool log "$SUBMISSION_ID" --keychain-profile "Prism-Notary"
```

修复问题后必须重新签名、重新归档和重新提交，不得复用失败归档。

## 7. 干净 Mac 验收

在未安装开发证书、未运行过该 build 的受支持 Mac 上：

1. 从真实发布地址下载最终 ZIP，不使用 AirDrop 或本地文件共享替代下载路径。
2. 解压后检查 `xattr -l Prism.app`，确认下载隔离属性存在。
3. 双击启动并确认 Gatekeeper 没有“开发者无法验证”或“应用已损坏”提示。
4. 完成新建账本、退出后重开并读取账本、行情 Provider API Key 新建/读取/删除、CSV 选择、官方来源失败降级和事实简报 smoke test；确认 `Application Support/Prism`、`prism.sqlite3` 及相关数据文件均为 owner-only，且 Keychain 中没有创建 Prism 运行时项目。
5. 在“设置 → 云分析”确认初始未选择 Provider；分别选择 OpenAI 与 DeepSeek，保存并测试各自固定模型 `gpt-5.6-sol`、`deepseek-v4-pro` 的个人 API Key。确认主数据库中的两个凭据记录独立、空闲时切换不会删除另一把 Key、分析/连接测试/凭证操作期间不能切换。确认 UI 按 Provider 披露 BYOK 费用、数据处理规则、完整字段路径/类型/允许的匿名 metric ID，并说明不提供当前 exact 数值预览。OpenAI 必须披露 `store:false` 的边界；DeepSeek 必须披露其开放平台条款、隐私政策及没有等价保证。确认 Account 仅发送匿名聚合证据，不发送 Asset/Account/Institution 名称、金融账号、逐账户余额、Transfer 明细、备注或路径；资讯按 Provider 复核，DeepSeek 初始不发送任何资讯。
6. 分别完成每个 Provider 的首次手动使用确认，在“分析”页生成报告并确认统一加密历史同时显示 Provider 与模型。DeepSeek 报告不得保存或显示 `reasoning_content`。随后在“云分析”设置完成当前 Provider 的连接测试、发送预览和费用确认后开启每日自动分析；验证切换或取消 Provider 会先确认并关闭每日自动分析，且新 Provider 必须重新测试、预览和授权。每日任务只在 Prism 活动期间按北京时间触发、同日不重复、资讯失败时仍生成纯财务报告，退出重开后能恢复历史。
7. 分别删除 OpenAI 与 DeepSeek API Key，确认删除当前 Key 会取消在途生成并撤销每日授权，但不删除另一把 Key 或报告历史；退出重开并确认其余本地数据仍可读取。随后执行彻底删除，确认完整 `Application Support/Prism` 数据目录（包括主数据库中的两把 API Key、报告密钥和 epoch）、Provider 选择/确认、每日授权、北京时间设置和最近 30 天执行日志均删除且不会被晚到任务重建。
8. 再次启动，确认进入全新数据引导，且不会从 Keychain 或其他构建的数据根恢复任何 Prism 数据。

只有签名、公证、stapling、Gatekeeper 和上述 smoke test 均有当次发行证据时，才可勾选商业发布门禁。

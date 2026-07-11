# Prism Developer ID 直发设计

- 状态：已确认实施
- 日期：2026-07-11
- 首发渠道：Developer ID 官网直发
- 应用版本：0.1.0（build 1）

## 1. 目标与边界

Prism 首发采用 Developer ID Application 签名、公证和 stapling，通过项目发布页提供经验证的 ZIP。开发与 CI 在没有发行证书时仍能生成结构相同的 ad-hoc 本地产物，但该产物必须明确标记为不可分发，不能绕过真实签名、公证或 Gatekeeper 门禁。

本阶段不加入 Mac App Store、App Sandbox、自动更新、支付、遥测或新的网络能力。以后增加 App Store 变体时使用独立 entitlements 和发行脚本，不改变账本、行情或持仓情报的业务边界。

## 2. 应用身份与包结构

发行元数据使用一个受版本控制的 `Distribution/Info.plist`：

- `CFBundleIdentifier`：`com.wadesheng.Prism`
- `CFBundleShortVersionString`：`0.1.0`
- `CFBundleVersion`：`1`
- `LSMinimumSystemVersion`：`15.0`
- `LSApplicationCategoryType`：`public.app-category.finance`
- `CFBundleIconFile`：`Prism.icns`

发行包固定为 `dist/release/Prism.app`，包含 `Contents/MacOS/Prism`、`Contents/Resources/Prism.icns` 和 `Contents/Info.plist`。可上传公证的归档固定为 `dist/release/Prism-0.1.0-1.zip`。

## 3. 图标方向

图标使用原创、无文字的几何棱镜标志：深靛蓝圆角底板，中心由青绿、蓝紫半透明切面构成的三棱镜，一束暖白光进入并分解成克制的彩色光带。形状在 16 px 仍可辨识，避免证券 K 线、货币符号或与投资收益相关的暗示。

源文件为可审计 SVG；脚本确定性生成 Apple 标准 16–1024 px iconset 和 `Prism.icns`。不使用 SF Symbols 作为商标或 App 图标，也不依赖生成式图片的不可复现输出。

## 4. 签名与权限

`Distribution/Prism.entitlements` 保持空字典。Developer ID 直发不启用 App Sandbox，也不授予 JIT、禁用库验证、调试附加、摄像头、麦克风、位置或 Apple Events 权限。应用现有 HTTPS 请求、loopback Ollama、Keychain 和用户主动选择的 CSV 文件不需要额外 Developer ID entitlement。

本地模式用 ad-hoc 签名配合 Hardened Runtime，仅验证包结构；发行模式必须由调用方提供 `Developer ID Application` identity，并要求安全时间戳。脚本不得把证书名称、Apple ID、Team ID、app-specific password 或 API key 写入仓库。

## 5. 公证与发布流程

发行流程分成四个可独立验证的动作：

1. `package`：Release 编译、组装 app、复制图标、签名并验证包。
2. `archive`：用 `ditto` 生成保留资源 fork 的 ZIP。
3. `notarize`：用调用方提供的 Keychain profile 执行 `notarytool submit --wait`。
4. `staple`：对 app 执行 `stapler staple` 与 `stapler validate`，重新归档后执行 `spctl`。

没有真实 identity 时只允许 `--local`；`--notarize` 必须同时具备非 ad-hoc identity 和 Keychain profile，否则在上传前失败。

## 6. 发布材料与隐私

仓库提供与当前实现一致的隐私政策和最终用户许可协议草案：财务账本、行情缓存、资讯缓存和本地模型输入默认留在 Mac；只有用户启用的数据来源会收到有限请求；产品永远不提供银行/券商直连、自动交易、具体证券推荐、税务申报或家庭多成员协作。

支持入口使用公开仓库 Issue URL，不在包内写入个人邮箱。正式发布前，发行方必须完成法律审阅、来源条款当日复核和独立安全审计。

## 7. 自动化验收

发行验证器必须证明：

- 版本、build、bundle ID、最低系统和分类完整；
- 主二进制为 Release 构建，图标存在且包含 1024 px 表示；
- app 使用 Hardened Runtime，且没有 `get-task-allow` 或其他禁止 entitlement；
- 包内没有测试文件、明文密钥、`.DS_Store`、符号链接逃逸或可写的可执行文件；
- 本地包通过 `codesign --verify --strict --deep`；
- 真实发行包额外通过 Developer ID identity、时间戳、公证 ticket、`stapler validate` 与 Gatekeeper 检查。

证书缺失时，真实签名、公证和干净 Mac Gatekeeper 验证保持未完成，不得描述为商业发布就绪。

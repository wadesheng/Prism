# 本机个人 Release 使用独立数据空间

`package_release.sh --local` 编译时定义 `PRISM_LOCAL_PERSONAL_RELEASE`，把本人日常使用的数据保存在 `Application Support/Prism Local`，与 Debug、E2E 和视觉验收使用的 `Prism Development` 完全隔离；Developer ID 发行版仍独占 `Application Support/Prism`。三种构建都在各自主目录中使用 owner-only 的主 SQLite 数据库保存账本及所有运行时秘密，不读取或写入 macOS Keychain。这样重新运行开发样例不会污染本人日常账本，而“彻底删除本地数据”只需清理当前构建的 Application Support 数据目录、偏好与系统注册即可完整移除由 Prism 管理的存储和凭据。原先针对本地密钥文件、本机登录 Keychain 与 Data Protection Keychain 的差异化决定已由 ADR 0046 取代。

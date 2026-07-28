# Prism 运行时秘密统一保存在主 SQLite 数据库

Prism 不再使用 macOS Keychain 保存任何应用运行时数据。原先位于 Keychain 或独立本地密钥文件中的账本、行情缓存、资讯缓存、顾问报告和本地诊断存储密钥，以及 Twelve Data、OpenAI、DeepSeek Provider API Key 和顾问报告 epoch 状态，全部作为分域记录保存在当前构建 owner-only 的主 SQLite 数据库中。数据库内保存一个启动所需的 vault root，其余值按 namespace/name 派生子密钥并使用带关联数据的 ChaChaPoly 封装，避免 API Key 等值以直接可搜索的明文出现在普通数据库页或 WAL 中，并能发现记录错配和偶发损坏。Provider 凭据仍按 Provider 隔离，备份和可读导出仍明确排除 API Key、自动化状态及其他运行时秘密。

账本 AES-GCM 与各独立文件现有的 ChaChaPoly 认证加密格式继续保留，用于发现错误密钥、篡改、截断、重放到错误记录和格式损坏；但 vault root、存储密钥与密文处于同一个 Application Support 数据空间后，它们不再提供独立的静态数据保密边界。能够读取整份主数据库的主体也能取得 vault root，因此不能把数据库内封装描述为抵抗该读取者的加密。Prism 的本地静态数据保护依赖 macOS 用户账户、磁盘加密、owner-only 目录/文件权限和用户主动创建的口令保护备份。顾问 epoch 状态与报告历史也处于同一可复制数据空间，因此攻击者或用户整体复制、恢复或回滚完整 Application Support 目录时，可能同时回滚报告和锚点；跨目录的独立回滚检测保证不再成立，产品和测试不得继续作出该承诺。

构建隔离保持不变：普通 Debug/E2E 使用 `Application Support/Prism Development`，本机个人 Release 使用 `Application Support/Prism Local`，Developer ID 发行版使用 `Application Support/Prism`。三者各自拥有独立主数据库，不自动读取或迁移另一个构建的数据。彻底删除当前构建时，删除其完整 Application Support 数据目录即可同时移除账本、缓存密钥、报告密钥、诊断密钥、Provider 凭据和 epoch 状态；还需独立清理 UserDefaults、通知与登录项，但不再执行 Prism 运行时 Keychain 清理。

旧开发/本机版本的 owner-only `DevelopmentKeys` 文件在对应存储首次打开时按“写入 Vault、回读比对、删除旧文件”的顺序迁移；冲突或旧文件清理失败均 fail closed。删除 Vault 项启用 SQLite `secure_delete` 并截断 WAL；Vault 中仍有密文而 root 记录缺失时禁止生成新 root。此前 Developer ID 构建已经写入 Keychain 的值不会被现行运行时读取、迁移或清理，因此这类旧发行数据不能直接原地升级；应先用创建它的旧构建完成受控导出，或另行设计明确授权的一次性迁移工具。

本决定取代 ADR 0031 中关于两个顾问 API Key 使用独立 Keychain 项的存储部分，以及 ADR 0045 中本地密钥文件、登录 Keychain 和 Data Protection Keychain 的差异化存储部分；Provider 选择语义和三种构建的数据根隔离仍然有效。

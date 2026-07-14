import Foundation

enum BackupWorkflowValidationError: Error, Equatable, Sendable {
    case ledgerUnavailable
    case invalidPassphrase
    case passphraseMismatch
}

enum BackupPassphraseRules {
    static func exportError(
        hasSnapshot: Bool,
        passphrase: String,
        confirmation: String
    ) -> BackupWorkflowValidationError? {
        guard hasSnapshot else { return .ledgerUnavailable }
        guard isValid(passphrase) else { return .invalidPassphrase }
        guard passphrase == confirmation else { return .passphraseMismatch }
        return nil
    }

    static func isValid(_ passphrase: String) -> Bool {
        let bytes = Data(passphrase.precomposedStringWithCanonicalMapping.utf8).count
        return (12...1_024).contains(bytes)
    }
}

struct PendingBackupRestore: Equatable, Sendable {
    let payload: PrismBackupPayload
    private(set) var isConfirmed = false

    var preview: BackupRestorePreview {
        BackupRestorePreview(payload: payload)
    }

    var confirmedSnapshot: LedgerSnapshot? {
        isConfirmed ? payload.snapshot : nil
    }

    mutating func confirm() {
        isConfirmed = true
    }
}

enum BackupWorkflowCopy {
    static let scope =
        "包含财务账本、账户与机构、资产归属、转账历史、汇率、分析输入、导入审计、周期报告历史、行动计划历史与完整顾问报告历史；不含缓存、API Key、自动分析授权、时间设置、每日执行状态、资讯和应用偏好。"
    static let passphraseWarning =
        "备份口令至少 12 个 UTF-8 字节。Prism 不保存口令，遗失后无法找回或恢复备份。"

    static func message(for error: Error) -> String {
        switch error {
        case BackupWorkflowValidationError.ledgerUnavailable:
            return "账本尚未载入，无法创建备份。"
        case BackupWorkflowValidationError.invalidPassphrase,
             PrismBackupError.invalidPassphrase:
            return "口令长度不符合要求，请使用至少 12 个字符的独立口令。"
        case BackupWorkflowValidationError.passphraseMismatch:
            return "两次输入的口令不一致。"
        case PrismBackupError.authenticationFailed:
            return "备份口令错误，或备份内容已被修改。"
        case PrismBackupError.unsupportedFormat:
            return "此备份格式或版本不受当前 Prism 支持。"
        case PrismBackupError.payloadTooLarge:
            return "备份文件超过 Prism 支持的完整历史安全上限。"
        case PrismBackupError.invalidEnvelope,
             PrismBackupError.derivationFailed,
             PrismBackupError.randomGenerationFailed:
            return "备份文件无法安全验证。"
        default:
            return "备份操作失败，现有账本未被更改。"
        }
    }
}

struct PrismBackupFileReader: Sendable {
    let maximumBytes: Int

    init(maximumBytes: Int = PrismBackupService.maximumSupportedBytes) {
        self.maximumBytes = maximumBytes
    }

    func read(from url: URL) throws -> Data {
        guard maximumBytes > 0 else { throw PrismBackupError.payloadTooLarge }
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
        ])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true else {
            throw PrismBackupError.invalidEnvelope
        }
        guard let fileSize = values.fileSize,
              fileSize >= 0,
              fileSize <= maximumBytes else {
            throw PrismBackupError.payloadTooLarge
        }

        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else {
            throw PrismBackupError.payloadTooLarge
        }
        return data
    }
}

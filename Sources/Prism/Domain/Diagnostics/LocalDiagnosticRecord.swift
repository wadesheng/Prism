import Foundation

enum LocalDiagnosticEventCode: String, Codable, CaseIterable, Sendable {
    case appLaunched = "app_launched"
    case ledgerOpened = "ledger_opened"
    case backupCreated = "backup_created"
    case backupRestored = "backup_restored"
    case assetImported = "asset_imported"
    case marketDataRefreshed = "market_data_refreshed"
    case intelligenceRefreshed = "intelligence_refreshed"
    case dailyBriefGenerated = "daily_brief_generated"
    case actionPlanSaved = "action_plan_saved"
    case periodicReportGenerated = "periodic_report_generated"
    case allLocalDataDeleted = "all_local_data_deleted"
}

enum LocalDiagnosticResult: String, Codable, CaseIterable, Sendable {
    case succeeded
    case failed
    case incomplete
}

enum LocalDiagnosticFailure: String, Codable, CaseIterable, Sendable {
    case keychainLocked = "keychain_locked"
    case accessDenied = "access_denied"
    case keyMissingOrMalformed = "key_missing_or_malformed"
    case storageUnavailable = "storage_unavailable"
    case storageFull = "storage_full"
    case dataCorrupt = "data_corrupt"
    case incompatibleFormat = "incompatible_format"
    case networkUnavailable = "network_unavailable"
    case providerUnavailable = "provider_unavailable"
    case validationFailed = "validation_failed"
    case operationCancelled = "operation_cancelled"
    case diagnosticWriteFailed = "diagnostic_write_failed"
    case unknown
}

enum LocalDiagnosticValidationError: Error, Equatable, Sendable {
    case invalidFormatVersion
    case invalidOccurredAt
    case invalidResultFailure
    case invalidAppVersion
    case invalidRevision
    case tooManyRecords
    case duplicateRecord
}

struct LocalDiagnosticRecord: Codable, Equatable, Identifiable, Sendable {
    static let currentFormatVersion = 1
    static let maximumAppVersionBytes = 64
    static let maximumFutureClockSkew: TimeInterval = 5 * 60

    let id: UUID
    let formatVersion: Int
    let occurredAt: Date
    let eventCode: LocalDiagnosticEventCode
    let result: LocalDiagnosticResult
    let failure: LocalDiagnosticFailure?
    let appVersion: String

    init(
        id: UUID,
        formatVersion: Int = Self.currentFormatVersion,
        occurredAt: Date,
        eventCode: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?,
        appVersion: String,
        referenceDate: Date = Date()
    ) throws {
        guard formatVersion == Self.currentFormatVersion else {
            throw LocalDiagnosticValidationError.invalidFormatVersion
        }
        guard BusinessDateValidator.isSupportedUTCInstant(occurredAt),
              BusinessDateValidator.isSupportedUTCInstant(referenceDate),
              occurredAt <= referenceDate.addingTimeInterval(Self.maximumFutureClockSkew) else {
            throw LocalDiagnosticValidationError.invalidOccurredAt
        }
        switch (result, failure) {
        case (.succeeded, nil), (.failed, .some), (.incomplete, .some):
            break
        default:
            throw LocalDiagnosticValidationError.invalidResultFailure
        }
        let normalizedVersion = appVersion.precomposedStringWithCanonicalMapping
        let versionBytes = Data(normalizedVersion.utf8).count
        let containsUnsafeScalar = normalizedVersion.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
        guard normalizedVersion == appVersion,
              (1...Self.maximumAppVersionBytes).contains(versionBytes),
              !containsUnsafeScalar,
              appVersion.trimmingCharacters(in: .whitespacesAndNewlines) == appVersion else {
            throw LocalDiagnosticValidationError.invalidAppVersion
        }
        self.id = id
        self.formatVersion = formatVersion
        self.occurredAt = occurredAt
        self.eventCode = eventCode
        self.result = result
        self.failure = failure
        self.appVersion = appVersion
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case formatVersion
        case occurredAt
        case eventCode
        case result
        case failure
        case appVersion
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: values.decode(UUID.self, forKey: .id),
            formatVersion: values.decode(Int.self, forKey: .formatVersion),
            occurredAt: values.decode(Date.self, forKey: .occurredAt),
            eventCode: values.decode(LocalDiagnosticEventCode.self, forKey: .eventCode),
            result: values.decode(LocalDiagnosticResult.self, forKey: .result),
            failure: values.decodeIfPresent(LocalDiagnosticFailure.self, forKey: .failure),
            appVersion: values.decode(String.self, forKey: .appVersion)
        )
    }
}

struct LocalDiagnosticsHistory: Codable, Equatable, Sendable {
    static let maximumRecords = 100

    let revision: Int
    let records: [LocalDiagnosticRecord]

    init(revision: Int, records: [LocalDiagnosticRecord]) throws {
        guard revision >= 0 else {
            throw LocalDiagnosticValidationError.invalidRevision
        }
        guard records.count <= Self.maximumRecords else {
            throw LocalDiagnosticValidationError.tooManyRecords
        }
        guard Set(records.map(\.id)).count == records.count else {
            throw LocalDiagnosticValidationError.duplicateRecord
        }
        self.revision = revision
        self.records = records.sorted(by: Self.comesBefore)
    }

    private static func comesBefore(
        _ lhs: LocalDiagnosticRecord,
        _ rhs: LocalDiagnosticRecord
    ) -> Bool {
        if lhs.occurredAt != rhs.occurredAt {
            return lhs.occurredAt > rhs.occurredAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private enum CodingKeys: String, CodingKey {
        case revision
        case records
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            revision: values.decode(Int.self, forKey: .revision),
            records: values.decode([LocalDiagnosticRecord].self, forKey: .records)
        )
    }
}

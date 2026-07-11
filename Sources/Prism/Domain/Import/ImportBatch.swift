import Foundation

public enum ImportBatchError: Error, Equatable, Sendable {
    case invalidSourceRow
    case valuationAssetMismatch
    case invalidIdentityFingerprint
    case invalidCandidateFingerprint
    case invalidSourceID
    case invalidSourceDisplayName
    case invalidFileName
    case invalidFileFingerprint
    case invalidImportedAt
    case invalidRevertedAt
    case invalidMappingVersion(Int)
    case invalidAcceptedRowCount(Int)
    case invalidRejectedRowCount
    case invalidWarningCount
    case duplicateSourceRow(Int)
    case duplicateAssetID(UUID)
    case duplicateValuationID(UUID)
    case duplicateIdentityFingerprint(String)
}

public struct ImportedAssetRecord: Codable, Equatable, Hashable, Sendable {
    public let sourceRow: Int
    public let asset: Asset
    public let valuation: Valuation
    public let identityFingerprint: String?
    public let candidateFingerprint: String

    public init(
        sourceRow: Int,
        asset: Asset,
        valuation: Valuation,
        identityFingerprint: String?,
        candidateFingerprint: String
    ) throws {
        guard sourceRow >= 2 else { throw ImportBatchError.invalidSourceRow }
        guard valuation.assetID == asset.id else {
            throw ImportBatchError.valuationAssetMismatch
        }
        if let identityFingerprint,
           !ImportFingerprint.isValid(identityFingerprint) {
            throw ImportBatchError.invalidIdentityFingerprint
        }
        guard ImportFingerprint.isValid(candidateFingerprint) else {
            throw ImportBatchError.invalidCandidateFingerprint
        }
        self.sourceRow = sourceRow
        self.asset = asset
        self.valuation = valuation
        self.identityFingerprint = identityFingerprint
        self.candidateFingerprint = candidateFingerprint
    }

    private enum CodingKeys: String, CodingKey {
        case sourceRow, asset, valuation, identityFingerprint, candidateFingerprint
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sourceRow: container.decode(Int.self, forKey: .sourceRow),
            asset: container.decode(Asset.self, forKey: .asset),
            valuation: container.decode(Valuation.self, forKey: .valuation),
            identityFingerprint: container.decodeIfPresent(
                String.self,
                forKey: .identityFingerprint
            ),
            candidateFingerprint: container.decode(String.self, forKey: .candidateFingerprint)
        )
    }
}

public struct ImportBatch: Codable, Equatable, Hashable, Sendable {
    public static let currentMappingVersion = 1
    public static let maximumAcceptedRowCount = 10_000
    public static let maximumSourceRowCount = 100_000

    public let id: UUID
    public let sourceID: String
    public let sourceDisplayName: String
    public let fileName: String
    public let fileFingerprint: String
    public let importedAt: Date
    public let mappingVersion: Int
    public let mapping: AssetImportMapping
    public let acceptedRows: [ImportedAssetRecord]
    public let rejectedRowCount: Int
    public let warningCount: Int
    public let revertedAt: Date?

    public init(
        id: UUID = UUID(),
        sourceID: String,
        sourceDisplayName: String,
        fileName: String,
        fileFingerprint: String,
        importedAt: Date,
        mappingVersion: Int = Self.currentMappingVersion,
        mapping: AssetImportMapping = .standard,
        acceptedRows: [ImportedAssetRecord],
        rejectedRowCount: Int,
        warningCount: Int,
        revertedAt: Date? = nil
    ) throws {
        let normalizedSourceID = sourceID.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedDisplayName = sourceDisplayName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let normalizedFileName = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isSafeText(normalizedSourceID, maximum: 128) else {
            throw ImportBatchError.invalidSourceID
        }
        guard Self.isSafeText(normalizedDisplayName, maximum: 255) else {
            throw ImportBatchError.invalidSourceDisplayName
        }
        guard Self.isSafeText(normalizedFileName, maximum: 255),
              !normalizedFileName.contains("/"),
              !normalizedFileName.contains("\\") else {
            throw ImportBatchError.invalidFileName
        }
        guard ImportFingerprint.isValid(fileFingerprint) else {
            throw ImportBatchError.invalidFileFingerprint
        }
        guard mappingVersion == Self.currentMappingVersion else {
            throw ImportBatchError.invalidMappingVersion(mappingVersion)
        }
        guard (1...Self.maximumAcceptedRowCount).contains(acceptedRows.count) else {
            throw ImportBatchError.invalidAcceptedRowCount(acceptedRows.count)
        }
        guard (0...Self.maximumSourceRowCount).contains(rejectedRowCount) else {
            throw ImportBatchError.invalidRejectedRowCount
        }
        guard (0...Self.maximumSourceRowCount).contains(warningCount) else {
            throw ImportBatchError.invalidWarningCount
        }
        let canonicalImportedAt = try Self.canonicalDate(
            importedAt,
            error: .invalidImportedAt
        )
        let canonicalRevertedAt: Date?
        if let revertedAt {
            let value = try Self.canonicalDate(revertedAt, error: .invalidRevertedAt)
            guard value >= canonicalImportedAt else {
                throw ImportBatchError.invalidRevertedAt
            }
            canonicalRevertedAt = value
        } else {
            canonicalRevertedAt = nil
        }

        var sourceRows = Set<Int>()
        var assetIDs = Set<UUID>()
        var valuationIDs = Set<UUID>()
        var identities = Set<String>()
        for row in acceptedRows {
            guard sourceRows.insert(row.sourceRow).inserted else {
                throw ImportBatchError.duplicateSourceRow(row.sourceRow)
            }
            guard assetIDs.insert(row.asset.id).inserted else {
                throw ImportBatchError.duplicateAssetID(row.asset.id)
            }
            guard valuationIDs.insert(row.valuation.id).inserted else {
                throw ImportBatchError.duplicateValuationID(row.valuation.id)
            }
            if let identity = row.identityFingerprint,
               !identities.insert(identity).inserted {
                throw ImportBatchError.duplicateIdentityFingerprint(identity)
            }
        }

        self.id = id
        self.sourceID = normalizedSourceID
        self.sourceDisplayName = normalizedDisplayName
        self.fileName = normalizedFileName
        self.fileFingerprint = fileFingerprint
        self.importedAt = canonicalImportedAt
        self.mappingVersion = mappingVersion
        self.mapping = mapping
        self.acceptedRows = acceptedRows
        self.rejectedRowCount = rejectedRowCount
        self.warningCount = warningCount
        self.revertedAt = canonicalRevertedAt
    }

    public var isReverted: Bool { revertedAt != nil }

    public func reverting(at date: Date) throws -> ImportBatch {
        try ImportBatch(
            id: id,
            sourceID: sourceID,
            sourceDisplayName: sourceDisplayName,
            fileName: fileName,
            fileFingerprint: fileFingerprint,
            importedAt: importedAt,
            mappingVersion: mappingVersion,
            mapping: mapping,
            acceptedRows: acceptedRows,
            rejectedRowCount: rejectedRowCount,
            warningCount: warningCount,
            revertedAt: date
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourceID, sourceDisplayName, fileName, fileFingerprint
        case importedAt, mappingVersion, mapping, acceptedRows, rejectedRowCount, warningCount
        case revertedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            sourceID: container.decode(String.self, forKey: .sourceID),
            sourceDisplayName: container.decode(String.self, forKey: .sourceDisplayName),
            fileName: container.decode(String.self, forKey: .fileName),
            fileFingerprint: container.decode(String.self, forKey: .fileFingerprint),
            importedAt: container.decode(Date.self, forKey: .importedAt),
            mappingVersion: container.decode(Int.self, forKey: .mappingVersion),
            mapping: try container.decodeIfPresent(
                AssetImportMapping.self,
                forKey: .mapping
            ) ?? .standard,
            acceptedRows: container.decode([ImportedAssetRecord].self, forKey: .acceptedRows),
            rejectedRowCount: container.decode(Int.self, forKey: .rejectedRowCount),
            warningCount: container.decode(Int.self, forKey: .warningCount),
            revertedAt: container.decodeIfPresent(Date.self, forKey: .revertedAt)
        )
    }

    private static func isSafeText(_ value: String, maximum: Int) -> Bool {
        !value.isEmpty
            && value.count <= maximum
            && value.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0)
            }
    }

    private static func canonicalDate(
        _ date: Date,
        error: ImportBatchError
    ) throws -> Date {
        let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite,
              let value = Int64(exactly: milliseconds) else { throw error }
        return Date(timeIntervalSince1970: Double(value) / 1_000)
    }
}

public enum ImportHistoryError: Error, Equatable, Sendable {
    case tooManyBatches(maximum: Int, actual: Int)
    case tooManyAcceptedRows(maximum: Int, actual: Int)
    case duplicateBatchID(UUID)
    case duplicateActiveFileFingerprint(String)
    case duplicateActiveAssetID(UUID)
    case duplicateActiveValuationID(UUID)
    case duplicateActiveIdentityFingerprint(String)
}

public struct ImportHistory: Codable, Equatable, Hashable, Sendable {
    public static let maximumBatchCount = 100
    public static let maximumAcceptedRowCount = 100_000
    public static let empty = ImportHistory(validatedBatches: [])

    public let batches: [ImportBatch]

    public init(batches: [ImportBatch]) throws {
        guard batches.count <= Self.maximumBatchCount else {
            throw ImportHistoryError.tooManyBatches(
                maximum: Self.maximumBatchCount,
                actual: batches.count
            )
        }
        let rowCount = batches.reduce(0) { $0 + $1.acceptedRows.count }
        guard rowCount <= Self.maximumAcceptedRowCount else {
            throw ImportHistoryError.tooManyAcceptedRows(
                maximum: Self.maximumAcceptedRowCount,
                actual: rowCount
            )
        }
        var batchIDs = Set<UUID>()
        var activeFiles = Set<String>()
        var activeAssets = Set<UUID>()
        var activeValuations = Set<UUID>()
        var activeIdentities = Set<String>()
        for batch in batches {
            guard batchIDs.insert(batch.id).inserted else {
                throw ImportHistoryError.duplicateBatchID(batch.id)
            }
            guard !batch.isReverted else { continue }
            guard activeFiles.insert(batch.fileFingerprint).inserted else {
                throw ImportHistoryError.duplicateActiveFileFingerprint(
                    batch.fileFingerprint
                )
            }
            for row in batch.acceptedRows {
                guard activeAssets.insert(row.asset.id).inserted else {
                    throw ImportHistoryError.duplicateActiveAssetID(row.asset.id)
                }
                guard activeValuations.insert(row.valuation.id).inserted else {
                    throw ImportHistoryError.duplicateActiveValuationID(row.valuation.id)
                }
                if let identity = row.identityFingerprint,
                   !activeIdentities.insert(identity).inserted {
                    throw ImportHistoryError.duplicateActiveIdentityFingerprint(identity)
                }
            }
        }
        self.batches = batches
    }

    private init(validatedBatches: [ImportBatch]) {
        batches = validatedBatches
    }

    private enum CodingKeys: String, CodingKey { case batches }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(batches: container.decode([ImportBatch].self, forKey: .batches))
    }
}

enum ImportFingerprint {
    static func isValid(_ value: String) -> Bool {
        value.count == 64
            && value.utf8.allSatisfy {
                ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
            }
    }
}

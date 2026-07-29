import Foundation

public enum FinancialReviewSessionError:
    Error,
    Equatable,
    Sendable
{
    case invalidPeriod
    case emptyScope
    case duplicateAccount(UUID)
    case duplicateAsset(UUID)
    case duplicateLiability(UUID)
    case invalidSourceLedgerRevision
    case invalidCompletionLedgerRevision
    case invalidTimeZoneIdentifier
    case invalidTimestamp
    case selectedAccountOutsideScope(UUID)
    case confirmationOutsideScope(UUID)
    case invalidConfirmationRevision
    case duplicateConfirmation(UUID)
    case invalidStatusTransition
    case duplicateOpenPeriod(
        FinancialReviewPeriod
    )
    case duplicateSession(UUID)
    case historyLimitExceeded
    case collectionLimitExceeded
}

public enum FinancialReviewSubjectKind:
    String,
    Codable,
    CaseIterable,
    Sendable
{
    case account
    case asset
    case liability
}

public enum FinancialReviewConfirmationBlocker:
    String,
    Codable,
    Equatable,
    Sendable
{
    case missingValuation
    case missingLiabilityObservation
    case missingExchangeRate
}

public struct FinancialReviewSubject:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let kind: FinancialReviewSubjectKind
    public let id: UUID
}

public struct FinancialReviewPeriod:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let start: FinancialDate
    public let end: FinancialDate

    public init(
        start: FinancialDate,
        end: FinancialDate
    ) throws {
        guard !financialReviewDatePrecedes(
            end,
            start
        ) else {
            throw FinancialReviewSessionError
                .invalidPeriod
        }
        self.start = start
        self.end = end
    }

    private enum CodingKeys:
        String,
        CodingKey
    {
        case start, end
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            start: values.decode(
                FinancialDate.self,
                forKey: .start
            ),
            end: values.decode(
                FinancialDate.self,
                forKey: .end
            )
        )
    }

    public func contains(
        _ date: FinancialDate
    ) -> Bool {
        !financialReviewDatePrecedes(
            date,
            start
        ) && !financialReviewDatePrecedes(
            end,
            date
        )
    }
}

public enum FinancialReviewSessionStatus:
    String,
    Codable,
    CaseIterable,
    Sendable
{
    case inProgress
    case paused
    case completed

    var isOpen: Bool {
        self != .completed
    }
}

public struct FinancialReviewFactConfirmation:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let subjectKind:
        FinancialReviewSubjectKind
    public let subjectID: UUID
    public let evidenceLedgerRevision: Int
    public let confirmedAt: Date

    public init(
        id: UUID = UUID(),
        subjectKind:
            FinancialReviewSubjectKind,
        subjectID: UUID,
        evidenceLedgerRevision: Int,
        confirmedAt: Date
    ) throws {
        guard evidenceLedgerRevision >= 0 else {
            throw FinancialReviewSessionError
                .invalidConfirmationRevision
        }
        self.id = id
        self.subjectKind = subjectKind
        self.subjectID = subjectID
        self.evidenceLedgerRevision =
            evidenceLedgerRevision
        self.confirmedAt =
            try canonicalReviewInstant(
                confirmedAt
            )
    }

    private enum CodingKeys:
        String,
        CodingKey
    {
        case id, subjectKind, subjectID
        case accountID
        case evidenceLedgerRevision
        case confirmedAt
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: values.decode(
                UUID.self,
                forKey: .id
            ),
            subjectKind:
                values.decodeIfPresent(
                    FinancialReviewSubjectKind
                        .self,
                    forKey: .subjectKind
                ) ?? .account,
            subjectID:
                values.decodeIfPresent(
                    UUID.self,
                    forKey: .subjectID
                ) ?? values.decode(
                    UUID.self,
                    forKey: .accountID
                ),
            evidenceLedgerRevision:
                values.decode(
                    Int.self,
                    forKey:
                        .evidenceLedgerRevision
                ),
            confirmedAt: values.decode(
                Date.self,
                forKey: .confirmedAt
            )
        )
    }

    public func encode(
        to encoder: Encoder
    ) throws {
        var values = encoder.container(
            keyedBy: CodingKeys.self
        )
        try values.encode(id, forKey: .id)
        try values.encode(
            subjectKind,
            forKey: .subjectKind
        )
        try values.encode(
            subjectID,
            forKey: .subjectID
        )
        try values.encode(
            evidenceLedgerRevision,
            forKey: .evidenceLedgerRevision
        )
        try values.encode(
            confirmedAt,
            forKey: .confirmedAt
        )
    }
}

public typealias
    FinancialReviewAccountConfirmation =
        FinancialReviewFactConfirmation

public struct FinancialReviewProgress:
    Equatable,
    Sendable
{
    public let completedSubjects:
        [FinancialReviewSubject]
    public let remainingSubjects:
        [FinancialReviewSubject]

    public let completedAccountIDs: [UUID]
    public let remainingAccountIDs: [UUID]
    public let completedAssetIDs: [UUID]
    public let remainingAssetIDs: [UUID]
    public let completedLiabilityIDs: [UUID]
    public let remainingLiabilityIDs: [UUID]

    public var completedCount: Int {
        completedSubjects.count
    }

    public var totalCount: Int {
        completedSubjects.count
            + remainingSubjects.count
    }

    public var isComplete: Bool {
        remainingSubjects.isEmpty
    }
}

public struct FinancialReviewSession:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public static let maximumAccountCount =
        LedgerSnapshot.maximumAccountCount
    public static let maximumAssetCount =
        PortfolioAnalysisInput
            .maximumAssetCount
    public static let maximumLiabilityCount =
        PortfolioAnalysisInput
            .maximumLiabilityCount
    public static let maximumSourceValuationCount =
        PortfolioAnalysisInput
            .maximumValuationCount
    public static let
        maximumSourceLiabilityObservationCount =
            LiabilityBalanceHistory
                .maximumObservationCount
    public static let maximumConfirmationCount =
        maximumAccountCount
            + maximumAssetCount

    public let id: UUID
    public let period: FinancialReviewPeriod
    public let initialAccountIDs: [UUID]
    public let initialAssetIDs: [UUID]
    public let initialLiabilityIDs: [UUID]
    public let sourceValuationIDs: [UUID]
    public let sourceLiabilityObservationIDs:
        [UUID]
    public let sourceLedgerRevision: Int
    public let completionLedgerRevision: Int?
    public let timeZoneIdentifier: String
    public let status:
        FinancialReviewSessionStatus
    public let startedAt: Date
    public let statusUpdatedAt: Date
    public let selectedAccountID: UUID?
    public let confirmations:
        [FinancialReviewAccountConfirmation]

    public init(
        id: UUID = UUID(),
        period: FinancialReviewPeriod,
        initialAccountIDs: [UUID],
        initialAssetIDs: [UUID] = [],
        initialLiabilityIDs: [UUID] = [],
        sourceValuationIDs: [UUID] = [],
        sourceLiabilityObservationIDs:
            [UUID] = [],
        sourceLedgerRevision: Int,
        completionLedgerRevision:
            Int? = nil,
        timeZoneIdentifier: String = "GMT",
        status: FinancialReviewSessionStatus,
        startedAt: Date,
        statusUpdatedAt: Date? = nil,
        selectedAccountID: UUID? = nil,
        confirmations:
            [FinancialReviewAccountConfirmation]
            = []
    ) throws {
        guard initialAccountIDs.count
                <= Self.maximumAccountCount,
              initialAssetIDs.count
                <= Self.maximumAssetCount,
              initialLiabilityIDs.count
                <= Self.maximumLiabilityCount,
              sourceValuationIDs.count
                <= Self
                    .maximumSourceValuationCount,
              sourceLiabilityObservationIDs
                .count
                <= Self
                    .maximumSourceLiabilityObservationCount,
              confirmations.count
                <= Self
                    .maximumConfirmationCount else {
            throw FinancialReviewSessionError
                .collectionLimitExceeded
        }
        guard sourceLedgerRevision >= 0 else {
            throw FinancialReviewSessionError
                .invalidSourceLedgerRevision
        }
        if let completionLedgerRevision {
            guard status == .completed,
                  completionLedgerRevision
                    >= 0 else {
                throw FinancialReviewSessionError
                    .invalidCompletionLedgerRevision
            }
        }
        guard TimeZone(
            identifier: timeZoneIdentifier
        ) != nil else {
            throw FinancialReviewSessionError
                .invalidTimeZoneIdentifier
        }
        let hasScope =
            !initialAccountIDs.isEmpty
            || !initialAssetIDs.isEmpty
            || !initialLiabilityIDs.isEmpty
        guard hasScope
                || (
                    status == .completed
                    && selectedAccountID == nil
                    && confirmations.isEmpty
                ) else {
            throw FinancialReviewSessionError
                .emptyScope
        }
        let accountIDs =
            initialAccountIDs.sorted {
                $0.uuidString
                    < $1.uuidString
            }
        for (index, accountID) in
            accountIDs.enumerated()
        where index > 0
            && accountIDs[index - 1]
                == accountID {
            throw FinancialReviewSessionError
                .duplicateAccount(accountID)
        }
        let assetIDs =
            initialAssetIDs.sorted {
                $0.uuidString
                    < $1.uuidString
            }
        for (index, assetID) in
            assetIDs.enumerated()
        where index > 0
            && assetIDs[index - 1]
                == assetID {
            throw FinancialReviewSessionError
                .duplicateAsset(assetID)
        }
        let liabilityIDs =
            initialLiabilityIDs.sorted {
                $0.uuidString
                    < $1.uuidString
            }
        for (index, liabilityID) in
            liabilityIDs.enumerated()
        where index > 0
            && liabilityIDs[index - 1]
                == liabilityID {
            throw FinancialReviewSessionError
                .duplicateLiability(
                    liabilityID
                )
        }
        if let selectedAccountID,
           !accountIDs.contains(
               selectedAccountID
           ) {
            throw FinancialReviewSessionError
                .selectedAccountOutsideScope(
                    selectedAccountID
                )
        }
        var confirmedSubjects:
            Set<FinancialReviewSubject> = []
        var confirmationIDs: Set<UUID> = []
        for confirmation in confirmations {
            let isInScope: Bool
            switch confirmation.subjectKind {
            case .account:
                isInScope = accountIDs.contains(
                    confirmation.subjectID
                )
            case .asset:
                isInScope = assetIDs.contains(
                    confirmation.subjectID
                )
            case .liability:
                isInScope = false
            }
            guard isInScope else {
                throw FinancialReviewSessionError
                    .confirmationOutsideScope(
                        confirmation.subjectID
                    )
            }
            guard confirmation
                    .evidenceLedgerRevision
                    > sourceLedgerRevision else {
                throw FinancialReviewSessionError
                    .invalidConfirmationRevision
            }
            guard confirmationIDs.insert(
                    confirmation.id
                  ).inserted,
                  confirmedSubjects.insert(
                    FinancialReviewSubject(
                        kind:
                            confirmation
                                .subjectKind,
                        id:
                            confirmation
                                .subjectID
                    )
                  ).inserted else {
                throw FinancialReviewSessionError
                    .duplicateConfirmation(
                        confirmation.subjectID
                    )
            }
        }
        let canonicalStart =
            try canonicalReviewInstant(
                startedAt
            )
        let canonicalStatusUpdate =
            try canonicalReviewInstant(
                statusUpdatedAt
                    ?? canonicalStart
            )
        guard canonicalStatusUpdate
                >= canonicalStart else {
            throw FinancialReviewSessionError
                .invalidTimestamp
        }
        self.id = id
        self.period = period
        self.initialAccountIDs = accountIDs
        self.initialAssetIDs = assetIDs
        self.initialLiabilityIDs =
            liabilityIDs
        self.sourceValuationIDs =
            Array(Set(sourceValuationIDs))
                .sorted {
                    $0.uuidString
                        < $1.uuidString
                }
        self.sourceLiabilityObservationIDs =
            Array(
                Set(
                    sourceLiabilityObservationIDs
                )
            ).sorted {
                $0.uuidString
                    < $1.uuidString
            }
        self.sourceLedgerRevision =
            sourceLedgerRevision
        self.completionLedgerRevision =
            completionLedgerRevision
        self.timeZoneIdentifier =
            timeZoneIdentifier
        self.status = status
        self.startedAt = canonicalStart
        self.statusUpdatedAt =
            canonicalStatusUpdate
        self.selectedAccountID =
            selectedAccountID
        self.confirmations =
            confirmations.sorted {
                if $0.confirmedAt
                    != $1.confirmedAt {
                    return $0.confirmedAt
                        < $1.confirmedAt
                }
                return $0.id.uuidString
                    < $1.id.uuidString
            }
    }

    public func progress(
        reconciledAccountIDs: Set<UUID>,
        valuedAssetIDs: Set<UUID> = [],
        reconciledAssetIDs: Set<UUID> = [],
        observedLiabilityIDs: Set<UUID> = []
    ) -> FinancialReviewProgress {
        let confirmedAccounts = Set(
            confirmations.compactMap {
                $0.subjectKind == .account
                    ? $0.subjectID : nil
            }
        )
        let confirmedAssets = Set(
            confirmations.compactMap {
                $0.subjectKind == .asset
                    ? $0.subjectID : nil
            }
        )
        let completedAccounts =
            confirmedAccounts.union(
            reconciledAccountIDs
        ).intersection(initialAccountIDs)
        let completedAssets =
            confirmedAssets
                .union(valuedAssetIDs)
                .union(reconciledAssetIDs)
                .intersection(initialAssetIDs)
        let completedLiabilities =
            observedLiabilityIDs
                .intersection(
                    initialLiabilityIDs
                )
        let completedSubjects =
            initialAccountIDs.compactMap {
                completedAccounts.contains($0)
                    ? FinancialReviewSubject(
                        kind: .account,
                        id: $0
                    ) : nil
            } + initialAssetIDs.compactMap {
                completedAssets.contains($0)
                    ? FinancialReviewSubject(
                        kind: .asset,
                        id: $0
                    ) : nil
            } + initialLiabilityIDs.compactMap {
                completedLiabilities.contains($0)
                    ? FinancialReviewSubject(
                        kind: .liability,
                        id: $0
                    ) : nil
            }
        let remainingSubjects =
            initialAccountIDs.compactMap {
                completedAccounts.contains($0)
                    ? nil
                    : FinancialReviewSubject(
                        kind: .account,
                        id: $0
                    )
            } + initialAssetIDs.compactMap {
                completedAssets.contains($0)
                    ? nil
                    : FinancialReviewSubject(
                        kind: .asset,
                        id: $0
                    )
            } + initialLiabilityIDs.compactMap {
                completedLiabilities.contains($0)
                    ? nil
                    : FinancialReviewSubject(
                        kind: .liability,
                        id: $0
                    )
            }
        return FinancialReviewProgress(
            completedSubjects:
                completedSubjects,
            remainingSubjects:
                remainingSubjects,
            completedAccountIDs:
                initialAccountIDs.filter(
                    completedAccounts.contains
                ),
            remainingAccountIDs:
                initialAccountIDs.filter {
                    !completedAccounts
                        .contains($0)
                },
            completedAssetIDs:
                initialAssetIDs.filter(
                    completedAssets.contains
                ),
            remainingAssetIDs:
                initialAssetIDs.filter {
                    !completedAssets
                        .contains($0)
                },
            completedLiabilityIDs:
                initialLiabilityIDs.filter(
                    completedLiabilities.contains
                ),
            remainingLiabilityIDs:
                initialLiabilityIDs.filter {
                    !completedLiabilities
                        .contains($0)
                }
        )
    }

    public func pausing(
        at instant: Date
    ) throws -> FinancialReviewSession {
        guard status == .inProgress else {
            throw FinancialReviewSessionError
                .invalidStatusTransition
        }
        return try replacing(
            status: .paused,
            statusUpdatedAt: instant
        )
    }

    public func resuming(
        at instant: Date
    ) throws -> FinancialReviewSession {
        guard status == .paused else {
            throw FinancialReviewSessionError
                .invalidStatusTransition
        }
        return try replacing(
            status: .inProgress,
            statusUpdatedAt: instant
        )
    }

    public func selecting(
        accountID: UUID,
        at instant: Date
    ) throws -> FinancialReviewSession {
        guard status.isOpen else {
            throw FinancialReviewSessionError
                .invalidStatusTransition
        }
        return try replacing(
            selectedAccountID: accountID,
            statusUpdatedAt: instant
        )
    }

    public func confirmingFact(
        accountID: UUID,
        evidenceLedgerRevision: Int,
        confirmedAt: Date
    ) throws -> FinancialReviewSession {
        guard status == .inProgress else {
            throw FinancialReviewSessionError
                .invalidStatusTransition
        }
        let confirmation =
            try FinancialReviewFactConfirmation(
                subjectKind: .account,
                subjectID: accountID,
                evidenceLedgerRevision:
                    evidenceLedgerRevision,
                confirmedAt: confirmedAt
            )
        return try replacing(
            statusUpdatedAt: confirmedAt,
            confirmations:
                confirmations + [confirmation]
        )
    }

    public func confirmingAssetFact(
        assetID: UUID,
        evidenceLedgerRevision: Int,
        confirmedAt: Date
    ) throws -> FinancialReviewSession {
        guard status == .inProgress else {
            throw FinancialReviewSessionError
                .invalidStatusTransition
        }
        let confirmation =
            try FinancialReviewFactConfirmation(
                subjectKind: .asset,
                subjectID: assetID,
                evidenceLedgerRevision:
                    evidenceLedgerRevision,
                confirmedAt: confirmedAt
            )
        return try replacing(
            statusUpdatedAt: confirmedAt,
            confirmations:
                confirmations + [confirmation]
        )
    }

    func completingIfNeeded(
        progress: FinancialReviewProgress,
        completionLedgerRevision: Int,
        at instant: Date
    ) throws -> FinancialReviewSession {
        guard status.isOpen,
              progress.isComplete else {
            return self
        }
        return try replacing(
            status: .completed,
            completionLedgerRevision:
                .some(
                    completionLedgerRevision
                ),
            selectedAccountID: .some(nil),
            statusUpdatedAt: instant
        )
    }

    private func replacing(
        status:
            FinancialReviewSessionStatus? = nil,
        completionLedgerRevision:
            Int?? = nil,
        selectedAccountID:
            UUID?? = nil,
        statusUpdatedAt: Date,
        confirmations:
            [FinancialReviewAccountConfirmation]?
            = nil
    ) throws -> FinancialReviewSession {
        try FinancialReviewSession(
            id: id,
            period: period,
            initialAccountIDs:
                initialAccountIDs,
            initialAssetIDs:
                initialAssetIDs,
            initialLiabilityIDs:
                initialLiabilityIDs,
            sourceValuationIDs:
                sourceValuationIDs,
            sourceLiabilityObservationIDs:
                sourceLiabilityObservationIDs,
            sourceLedgerRevision:
                sourceLedgerRevision,
            completionLedgerRevision:
                completionLedgerRevision
                    ?? self
                        .completionLedgerRevision,
            timeZoneIdentifier:
                timeZoneIdentifier,
            status: status ?? self.status,
            startedAt: startedAt,
            statusUpdatedAt:
                statusUpdatedAt,
            selectedAccountID:
                selectedAccountID
                    ?? self.selectedAccountID,
            confirmations:
                confirmations
                    ?? self.confirmations
        )
    }

    private enum CodingKeys:
        String,
        CodingKey
    {
        case id, period, initialAccountIDs
        case initialAssetIDs
        case initialLiabilityIDs
        case sourceValuationIDs
        case sourceLiabilityObservationIDs
        case sourceLedgerRevision, status
        case completionLedgerRevision
        case timeZoneIdentifier
        case startedAt, statusUpdatedAt
        case selectedAccountID, confirmations
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: values.decode(
                UUID.self,
                forKey: .id
            ),
            period: values.decode(
                FinancialReviewPeriod.self,
                forKey: .period
            ),
            initialAccountIDs:
                prismDecodeBoundedArray(
                    UUID.self,
                    from: values,
                    forKey:
                        .initialAccountIDs,
                    maximumCount:
                        Self.maximumAccountCount,
                    description:
                        "Financial review account scope exceeds its limit."
                ),
            initialAssetIDs:
                decodeLegacyFinancialReviewArray(
                    UUID.self,
                    from: values,
                    forKey:
                        .initialAssetIDs,
                    maximumCount:
                        Self.maximumAssetCount,
                    description:
                        "Financial review asset scope exceeds its limit."
                ),
            initialLiabilityIDs:
                decodeLegacyFinancialReviewArray(
                    UUID.self,
                    from: values,
                    forKey:
                        .initialLiabilityIDs,
                    maximumCount:
                        Self.maximumLiabilityCount,
                    description:
                        "Financial review liability scope exceeds its limit."
                ),
            sourceValuationIDs:
                decodeLegacyFinancialReviewArray(
                    UUID.self,
                    from: values,
                    forKey:
                        .sourceValuationIDs,
                    maximumCount:
                        Self
                            .maximumSourceValuationCount,
                    description:
                        "Financial review source valuations exceed their limit."
                ),
            sourceLiabilityObservationIDs:
                decodeLegacyFinancialReviewArray(
                    UUID.self,
                    from: values,
                    forKey:
                        .sourceLiabilityObservationIDs,
                    maximumCount:
                        Self
                            .maximumSourceLiabilityObservationCount,
                    description:
                        "Financial review source liability observations exceed their limit."
                ),
            sourceLedgerRevision:
                values.decode(
                    Int.self,
                    forKey:
                        .sourceLedgerRevision
                ),
            completionLedgerRevision:
                values.decodeIfPresent(
                    Int.self,
                    forKey:
                        .completionLedgerRevision
                ),
            timeZoneIdentifier:
                values.decodeIfPresent(
                    String.self,
                    forKey:
                        .timeZoneIdentifier
                ) ?? "GMT",
            status: values.decode(
                FinancialReviewSessionStatus.self,
                forKey: .status
            ),
            startedAt: values.decode(
                Date.self,
                forKey: .startedAt
            ),
            statusUpdatedAt:
                values.decode(
                    Date.self,
                    forKey:
                        .statusUpdatedAt
                ),
            selectedAccountID:
                values.decodeIfPresent(
                    UUID.self,
                    forKey:
                        .selectedAccountID
                ),
            confirmations:
                prismDecodeBoundedArray(
                    FinancialReviewAccountConfirmation
                        .self,
                    from: values,
                    forKey: .confirmations,
                    maximumCount:
                        Self
                            .maximumConfirmationCount,
                    description:
                        "Financial review confirmations exceed their limit."
                )
        )
    }

    var businessTimeZone: TimeZone {
        // The initializer and decoder reject unknown
        // identifiers, so this cannot fall back to a
        // different financial calendar.
        TimeZone(
            identifier: timeZoneIdentifier
        )!
    }
}

private func decodeLegacyFinancialReviewArray<
    Element: Decodable,
    Key: CodingKey
>(
    _ type: Element.Type,
    from container:
        KeyedDecodingContainer<Key>,
    forKey key: Key,
    maximumCount: Int,
    description: String
) throws -> [Element] {
    guard container.contains(key),
          try !container.decodeNil(
              forKey: key
          ) else {
        return []
    }
    return try prismDecodeBoundedArray(
        type,
        from: container,
        forKey: key,
        maximumCount: maximumCount,
        description: description
    )
}

public struct FinancialReviewSessionHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumSessionCount =
        1_000
    public static let empty =
        try! FinancialReviewSessionHistory()

    public let sessions:
        [FinancialReviewSession]

    public init(
        sessions: [FinancialReviewSession]
            = []
    ) throws {
        guard sessions.count
                <= Self.maximumSessionCount else {
            throw FinancialReviewSessionError
                .historyLimitExceeded
        }
        var ids: Set<UUID> = []
        var openPeriods:
            Set<FinancialReviewPeriod> = []
        for session in sessions {
            guard ids.insert(session.id)
                    .inserted else {
                throw FinancialReviewSessionError
                    .duplicateSession(session.id)
            }
            if session.status.isOpen,
               !openPeriods.insert(
                   session.period
               ).inserted {
                throw FinancialReviewSessionError
                    .duplicateOpenPeriod(
                        session.period
                    )
            }
        }
        self.sessions = sessions.sorted {
            if $0.startedAt != $1.startedAt {
                return $0.startedAt
                    < $1.startedAt
            }
            return $0.id.uuidString
                < $1.id.uuidString
        }
    }

    public func openSession(
        for period: FinancialReviewPeriod
    ) -> FinancialReviewSession? {
        sessions.first {
            $0.period == period
                && $0.status.isOpen
        }
    }

    public func replacing(
        _ session: FinancialReviewSession
    ) throws
        -> FinancialReviewSessionHistory
    {
        var values = sessions
        if let index = values.firstIndex(
            where: { $0.id == session.id }
        ) {
            values[index] = session
        } else {
            values.append(session)
        }
        return try FinancialReviewSessionHistory(
            sessions: values
        )
    }

    private enum CodingKeys:
        String,
        CodingKey
    {
        case sessions
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            sessions: prismDecodeBoundedArray(
                FinancialReviewSession.self,
                from: values,
                forKey: .sessions,
                maximumCount:
                    Self.maximumSessionCount,
                description:
                    "Financial review session history exceeds its limit."
            )
        )
    }
}

private func canonicalReviewInstant(
    _ date: Date
) throws -> Date {
    let milliseconds = (
        date.timeIntervalSince1970 * 1_000
    ).rounded(.towardZero)
    guard milliseconds.isFinite,
          let value = Int64(
              exactly: milliseconds
          ) else {
        throw FinancialReviewSessionError
            .invalidTimestamp
    }
    return Date(
        timeIntervalSince1970:
            Double(value) / 1_000
    )
}

func financialReviewDatePrecedes(
    _ lhs: FinancialDate,
    _ rhs: FinancialDate
) -> Bool {
    if lhs.year != rhs.year {
        return lhs.year < rhs.year
    }
    if lhs.month != rhs.month {
        return lhs.month < rhs.month
    }
    return lhs.day < rhs.day
}

struct FinancialReviewEvidenceResolver {
    static func progress(
        for session: FinancialReviewSession,
        portfolio: Portfolio,
        accounts: [Account],
        reconciliationHistory:
            ReconciliationHistory,
        securitiesReconciliationHistory:
            SecuritiesReconciliationHistory,
        liabilityBalanceHistory:
            LiabilityBalanceHistory,
        reconciliationWorkflowHistory:
            ReconciliationWorkflowHistory,
        reviewCadenceHistory:
            ReviewCadenceHistory,
        exchangeRateBook:
            ExchangeRateBook,
        reportingCurrency: Currency
    ) -> FinancialReviewProgress {
        let timeZone =
            session.businessTimeZone
        guard let exclusive = cutoffExclusive(
            session.period.end,
            timeZone: timeZone
        ) else {
            return session.progress(
                reconciledAccountIDs: []
            )
        }
        let accountsByID = Dictionary(
            uniqueKeysWithValues:
                accounts.map { ($0.id, $0) }
        )
        let assetsByID = Dictionary(
            uniqueKeysWithValues:
                portfolio.assets.map {
                    ($0.id, $0)
                }
        )
        let liabilitiesByID = Dictionary(
            uniqueKeysWithValues:
                portfolio.liabilities.map {
                    ($0.id, $0)
                }
        )
        let evaluator = ReviewCadenceEvaluator()
        let cutoffRateBook = try? ExchangeRateBook(
            rates:
                exchangeRateBook.rates
                    .filter {
                        $0.asOf < exclusive
                    },
            snapshotDate:
                exclusive.addingTimeInterval(
                    -0.001
                )
        )

        func isConvertible(
            _ money: Money
        ) -> Bool {
            guard money.currency
                    != reportingCurrency else {
                return true
            }
            guard let cutoffRateBook else {
                return false
            }
            return (
                try? cutoffRateBook.convert(
                    money,
                    to: reportingCurrency
                )
            ) != nil
        }

        func accountBaselineIsUsable(
            _ accountID: UUID
        ) -> Bool {
            let accountAssets =
                portfolio.assets.filter {
                    !$0.isArchived
                        && $0.accountID
                            == accountID
                }
            guard !accountAssets.isEmpty else {
                return false
            }
            return accountAssets.allSatisfy {
                asset in
                let eligibleValuations =
                    portfolio.valuations
                        .filter {
                            valuation in
                            valuation.assetID
                                == asset.id
                                && valuation.asOf
                                    < exclusive
                        }
                guard let valuation =
                        eligibleValuations
                            .max(by: {
                                lhs,
                                rhs in
                                lhs.asOf
                                    < rhs.asOf
                            }) else {
                    return false
                }
                return isConvertible(
                    valuation.value
                )
            }
        }

        func workflowStatus(
            recordID: UUID,
            fallback: ReconciliationStatus
        ) -> ReconciliationStatus {
            reconciliationWorkflowHistory.events
                .filter {
                    $0.recordID == recordID
                }
                .max(by: {
                    $0.sequence < $1.sequence
                })?.status ?? fallback
        }

        func isFresh(
            _ evidenceDate: FinancialDate,
            cadence: ReviewCadence
        ) -> Bool {
            guard !evidenceDate.isAfter(
                session.period.end
            ) else {
                return false
            }
            guard cadence != .onDemand else {
                return true
            }
            guard let dueDate =
                    evaluator.nextDueDate(
                        after: evidenceDate,
                        cadence: cadence,
                        timeZone: timeZone
                    ) else {
                return false
            }
            return dueDate.isAfter(
                session.period.end
            )
        }

        func accountCadence(
            _ account: Account
        ) -> ReviewCadence {
            reviewCadenceHistory.latest(
                subjectKind: .account,
                subjectID: account.id
            )?.cadence
                ?? account.type
                    .defaultReviewCadence
        }

        func assetCadence(
            _ asset: Asset
        ) -> ReviewCadence {
            reviewCadenceHistory.latest(
                subjectKind:
                    .unassignedAsset,
                subjectID: asset.id
            )?.cadence
                ?? asset.category
                    .defaultReviewCadence
        }

        func liabilityCadence(
            _ liability: Liability
        ) -> ReviewCadence {
            reviewCadenceHistory.latest(
                subjectKind: .liability,
                subjectID: liability.id
            )?.cadence
                ?? liability.kind
                    .defaultReviewCadence
        }

        let reconciledCashAccounts = Set(
            reconciliationHistory.records
                .compactMap { record -> UUID? in
                    guard record.resultLedgerRevision
                            > session
                                .sourceLedgerRevision,
                          workflowStatus(
                              recordID: record.id,
                              fallback: record.status
                          ) == .reconciled,
                          let account =
                            accountsByID[
                                record.accountID
                            ],
                          isFresh(
                              record.snapshot.asOf,
                              cadence:
                                accountCadence(
                                    account
                                )
                          ),
                          isConvertible(
                              record.snapshot.balance
                          ),
                          accountBaselineIsUsable(
                              record.accountID
                          ) else {
                        return nil
                    }
                    return record.accountID
                }
        )
        let reconciledSecuritiesAccounts =
            Set(
                securitiesReconciliationHistory
                    .records.compactMap {
                        record -> UUID? in
                            let freshDecisions =
                                record.decisions
                                    .filter {
                                        isFresh(
                                            $0.snapshot
                                                .asOf,
                                            cadence:
                                                accountsByID[
                                                    record
                                                        .accountID
                                                ].map(
                                                    accountCadence
                                                ) ?? .onDemand
                                        )
                                    }
                        guard record
                                .resultLedgerRevision
                                > session
                                    .sourceLedgerRevision,
                              workflowStatus(
                                  recordID:
                                    record.id,
                                  fallback:
                                    record.status
                              ) == .reconciled,
                              let account =
                                accountsByID[
                                    record
                                        .accountID
                                ],
                              !freshDecisions
                                .isEmpty,
                              freshDecisions
                                .allSatisfy({
                                    isConvertible(
                                        $0.snapshot
                                            .currentValue
                                    )
                                }),
                              accountBaselineIsUsable(
                                  account.id
                              ) else {
                            return nil
                        }
                        return record.accountID
                    }
            )

        let sourceValuationIDs = Set(
            session.sourceValuationIDs
        )
        let valuedAssetIDs = Set(
            portfolio.valuations.compactMap {
                valuation -> UUID? in
                guard !sourceValuationIDs
                        .contains(valuation.id),
                      valuation.asOf < exclusive,
                      let evidenceDate =
                        financialDate(
                            valuation.asOf,
                            timeZone:
                                timeZone
                        ),
                      let asset =
                        assetsByID[
                            valuation.assetID
                        ],
                      isFresh(
                          evidenceDate,
                          cadence:
                            assetCadence(asset)
                      ),
                      isConvertible(
                          valuation.value
                      ) else {
                    return nil
                }
                return valuation.assetID
            }
        )
        let reconciledAssetIDs = Set(
            securitiesReconciliationHistory
                .records.flatMap {
                    record -> [UUID] in
                    guard record
                            .resultLedgerRevision
                            > session
                                .sourceLedgerRevision,
                          record.createdAt
                            < exclusive,
                          workflowStatus(
                              recordID: record.id,
                              fallback:
                                record.status
                          ) == .reconciled else {
                        return []
                    }
                    return record.decisions
                        .compactMap {
                            decision -> UUID? in
                            guard let assetID =
                                    decision.assetID,
                                  let asset =
                                    assetsByID[
                                        assetID
                                    ],
                                  isFresh(
                                      decision
                                        .snapshot
                                        .asOf,
                                      cadence:
                                        assetCadence(
                                            asset
                                        )
                                  ),
                                  isConvertible(
                                      decision
                                        .snapshot
                                        .currentValue
                                  ) else {
                                return nil
                            }
                            return assetID
                        }
                }
        )

        let inactiveObservationIDs = Set(
            liabilityBalanceHistory
                .reconciliationRecords
                .compactMap {
                    record -> UUID? in
                    let status =
                        workflowStatus(
                            recordID: record.id,
                            fallback:
                                .reconciled
                        )
                    return status == .undone
                        || status == .superseded
                        ? record.observationID
                        : nil
                }
        )
        let sourceObservationIDs = Set(
            session
                .sourceLiabilityObservationIDs
        )
        let observedLiabilityIDs = Set(
            liabilityBalanceHistory
                .observations.compactMap {
                    observation -> UUID? in
                    guard !sourceObservationIDs
                            .contains(
                                observation.id
                            ),
                          !inactiveObservationIDs
                            .contains(
                                observation.id
                            ),
                          !observation.asOf
                            .isAfter(
                                session.period
                                    .end
                            ),
                          let liability =
                            liabilitiesByID[
                                observation
                                    .liabilityID
                            ],
                          isFresh(
                              observation.asOf,
                              cadence:
                                liabilityCadence(
                                    liability
                                )
                          ),
                          isConvertible(
                              observation.balance
                          ) else {
                        return nil
                    }
                    return observation.liabilityID
                }
        )
        return session.progress(
            reconciledAccountIDs:
                reconciledCashAccounts.union(
                    reconciledSecuritiesAccounts
                ),
            valuedAssetIDs: valuedAssetIDs,
            reconciledAssetIDs:
                reconciledAssetIDs,
            observedLiabilityIDs:
                observedLiabilityIDs
        )
    }

    private static func cutoffExclusive(
        _ cutoff: FinancialDate,
        timeZone: TimeZone
    ) -> Date? {
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let start = calendar.date(
            from: DateComponents(
                year: cutoff.year,
                month: cutoff.month,
                day: cutoff.day
            )
        ) else {
            return nil
        }
        return calendar.date(
            byAdding: .day,
            value: 1,
            to: start
        )
    }

    private static func financialDate(
        _ instant: Date,
        timeZone: TimeZone
    ) -> FinancialDate? {
        FinancialDate.businessDate(
            from: instant,
            timeZone: timeZone
        )
    }
}

public extension LedgerSnapshot {
    func financialReviewProgress(
        for session: FinancialReviewSession
    ) -> FinancialReviewProgress {
        FinancialReviewEvidenceResolver.progress(
            for: session,
            portfolio: portfolio,
            accounts: accounts,
            reconciliationHistory:
                reconciliationHistory,
            securitiesReconciliationHistory:
                securitiesReconciliationHistory,
            liabilityBalanceHistory:
                liabilityBalanceHistory,
            reconciliationWorkflowHistory:
                reconciliationWorkflowHistory,
            reviewCadenceHistory:
                reviewCadenceHistory,
            exchangeRateBook:
                exchangeRateBook,
            reportingCurrency:
                reportingCurrency
        )
    }
}

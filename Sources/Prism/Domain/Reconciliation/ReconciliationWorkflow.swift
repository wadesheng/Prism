import Foundation

public enum ReconciliationTargetKind:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case cashAccount
    case securitiesAccount
    case liability
}

public enum ReconciliationBlockerKind:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case ambiguousMatch
    case invalidValue
    case missingExchangeRate
    case currencyConflict
    case unresolvedDifference
}

public enum ReconciliationWorkflowError:
    Error,
    Equatable,
    Sendable
{
    case invalidDraft
    case invalidBlockedScope
    case invalidEvent(UUID)
    case duplicateDraft(UUID)
    case duplicateEvent(UUID)
    case duplicateRecordSequence(recordID: UUID, sequence: Int)
    case invalidSequence(recordID: UUID, expected: Int, actual: Int)
    case invalidTransition(
        recordID: UUID,
        from: ReconciliationStatus,
        to: ReconciliationStatus
    )
    case missingRecord(UUID)
    case invalidCorrection(UUID)
    case historyLimitExceeded
}

public struct ReconciliationBlockedScope:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let kind: ReconciliationBlockerKind
    public let itemCount: Int
    public let value: Money?

    public init(
        kind: ReconciliationBlockerKind,
        itemCount: Int,
        value: Money?
    ) throws {
        guard itemCount > 0,
              itemCount <= 10_000,
              value?.amount ?? .zero >= .zero else {
            throw ReconciliationWorkflowError
                .invalidBlockedScope
        }
        self.kind = kind
        self.itemCount = itemCount
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case kind, itemCount, value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            kind: container.decode(
                ReconciliationBlockerKind.self,
                forKey: .kind
            ),
            itemCount: container.decode(
                Int.self,
                forKey: .itemCount
            ),
            value: container.decodeIfPresent(
                Money.self,
                forKey: .value
            )
        )
    }
}

public struct ReconciliationDraft:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public static let maximumRetainedFieldCount = 128

    public let id: UUID
    public let targetKind: ReconciliationTargetKind
    public let targetID: UUID
    public let sourceLedgerRevision: Int
    public let blockingScopes: [ReconciliationBlockedScope]
    public let retainedFields: [String: String]
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID = UUID(),
        targetKind: ReconciliationTargetKind,
        targetID: UUID,
        sourceLedgerRevision: Int,
        blockingScopes: [ReconciliationBlockedScope],
        retainedFields: [String: String] = [:],
        createdAt: Date,
        updatedAt: Date
    ) throws {
        let timestampsAreValid =
            createdAt.timeIntervalSinceReferenceDate.isFinite
                && updatedAt.timeIntervalSinceReferenceDate.isFinite
                && updatedAt >= createdAt
        let fieldsAreValid =
            retainedFields.count
                <= Self.maximumRetainedFieldCount
                && retainedFields.allSatisfy {
                    !$0.key.isEmpty
                        && $0.key.utf8.count <= 64
                        && $0.value.utf8.count <= 4_096
                        && $0.key.rangeOfCharacter(
                            from: .controlCharacters
                        ) == nil
                        && $0.value.rangeOfCharacter(
                            from: .controlCharacters
                        ) == nil
                }
        guard sourceLedgerRevision >= 0,
              timestampsAreValid,
              fieldsAreValid else {
            throw ReconciliationWorkflowError.invalidDraft
        }
        self.id = id
        self.targetKind = targetKind
        self.targetID = targetID
        self.sourceLedgerRevision = sourceLedgerRevision
        self.blockingScopes = blockingScopes
        self.retainedFields = retainedFields
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, targetKind, targetID, sourceLedgerRevision
        case blockingScopes, retainedFields, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        let scopes = try prismDecodeBoundedArray(
            ReconciliationBlockedScope.self,
            from: container,
            forKey: .blockingScopes,
            maximumCount: 10_000,
            description:
                "Reconciliation draft blockers exceed their limit."
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            targetKind: container.decode(
                ReconciliationTargetKind.self,
                forKey: .targetKind
            ),
            targetID: container.decode(
                UUID.self,
                forKey: .targetID
            ),
            sourceLedgerRevision: container.decode(
                Int.self,
                forKey: .sourceLedgerRevision
            ),
            blockingScopes: scopes,
            retainedFields: container.decode(
                [String: String].self,
                forKey: .retainedFields
            ),
            createdAt: container.decode(
                Date.self,
                forKey: .createdAt
            ),
            updatedAt: container.decode(
                Date.self,
                forKey: .updatedAt
            )
        )
    }
}

public struct ReconciliationWorkflowEvent:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let recordID: UUID
    public let targetKind: ReconciliationTargetKind
    public let targetID: UUID
    public let sequence: Int
    public let status: ReconciliationStatus
    public let blockingScopes: [ReconciliationBlockedScope]
    public let sourceLedgerRevision: Int
    public let resultLedgerRevision: Int
    public let occurredAt: Date
    public let correctsRecordID: UUID?
    public let replacementRecordID: UUID?

    public init(
        id: UUID = UUID(),
        recordID: UUID,
        targetKind: ReconciliationTargetKind,
        targetID: UUID,
        sequence: Int,
        status: ReconciliationStatus,
        blockingScopes: [ReconciliationBlockedScope],
        sourceLedgerRevision: Int,
        resultLedgerRevision: Int,
        occurredAt: Date,
        correctsRecordID: UUID? = nil,
        replacementRecordID: UUID? = nil
    ) throws {
        let (expectedResultRevision, overflow) =
            sourceLedgerRevision.addingReportingOverflow(1)
        let statusIsValid =
            status != .draft
                && (status != .partial
                    || !blockingScopes.isEmpty)
                && (status != .reconciled
                    || blockingScopes.isEmpty)
                && (status != .undone
                    || blockingScopes.isEmpty)
                && (status != .superseded
                    || (blockingScopes.isEmpty
                        && replacementRecordID != nil))
        let linksAreValid =
            (correctsRecordID == nil || sequence == 1)
                && (replacementRecordID == nil
                    || status == .superseded)
                && correctsRecordID != recordID
                && replacementRecordID != recordID
        guard sequence > 0,
              sourceLedgerRevision >= 0,
              !overflow,
              resultLedgerRevision == expectedResultRevision,
              occurredAt.timeIntervalSinceReferenceDate.isFinite,
              statusIsValid,
              linksAreValid else {
            throw ReconciliationWorkflowError
                .invalidEvent(id)
        }
        self.id = id
        self.recordID = recordID
        self.targetKind = targetKind
        self.targetID = targetID
        self.sequence = sequence
        self.status = status
        self.blockingScopes = blockingScopes
        self.sourceLedgerRevision = sourceLedgerRevision
        self.resultLedgerRevision = resultLedgerRevision
        self.occurredAt = occurredAt
        self.correctsRecordID = correctsRecordID
        self.replacementRecordID = replacementRecordID
    }

    private enum CodingKeys: String, CodingKey {
        case id, recordID, targetKind, targetID, sequence, status
        case blockingScopes, sourceLedgerRevision
        case resultLedgerRevision, occurredAt
        case correctsRecordID, replacementRecordID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            recordID: container.decode(
                UUID.self,
                forKey: .recordID
            ),
            targetKind: container.decode(
                ReconciliationTargetKind.self,
                forKey: .targetKind
            ),
            targetID: container.decode(
                UUID.self,
                forKey: .targetID
            ),
            sequence: container.decode(
                Int.self,
                forKey: .sequence
            ),
            status: container.decode(
                ReconciliationStatus.self,
                forKey: .status
            ),
            blockingScopes: prismDecodeBoundedArray(
                ReconciliationBlockedScope.self,
                from: container,
                forKey: .blockingScopes,
                maximumCount: 10_000,
                description:
                    "Reconciliation blockers exceed their limit."
            ),
            sourceLedgerRevision: container.decode(
                Int.self,
                forKey: .sourceLedgerRevision
            ),
            resultLedgerRevision: container.decode(
                Int.self,
                forKey: .resultLedgerRevision
            ),
            occurredAt: container.decode(
                Date.self,
                forKey: .occurredAt
            ),
            correctsRecordID: container.decodeIfPresent(
                UUID.self,
                forKey: .correctsRecordID
            ),
            replacementRecordID: container.decodeIfPresent(
                UUID.self,
                forKey: .replacementRecordID
            )
        )
    }
}

public struct ReconciliationWorkflowHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumDraftCount = 1_000
    public static let maximumEventCount = 30_000
    public static let empty = try! ReconciliationWorkflowHistory()

    public let drafts: [ReconciliationDraft]
    public let events: [ReconciliationWorkflowEvent]

    public init(
        drafts: [ReconciliationDraft] = [],
        events: [ReconciliationWorkflowEvent] = []
    ) throws {
        guard drafts.count <= Self.maximumDraftCount,
              events.count <= Self.maximumEventCount else {
            throw ReconciliationWorkflowError
                .historyLimitExceeded
        }
        guard Set(drafts.map(\.id)).count == drafts.count else {
            let duplicate = drafts.first {
                draft in drafts.filter { $0.id == draft.id }.count > 1
            }!
            throw ReconciliationWorkflowError
                .duplicateDraft(duplicate.id)
        }
        guard Set(events.map(\.id)).count == events.count else {
            let duplicate = events.first {
                event in events.filter { $0.id == event.id }.count > 1
            }!
            throw ReconciliationWorkflowError
                .duplicateEvent(duplicate.id)
        }
        let ordered = events.sorted(by: Self.eventPrecedes)
        for (recordID, recordEvents) in Dictionary(
            grouping: ordered,
            by: \.recordID
        ) {
            var previous: ReconciliationWorkflowEvent?
            for (index, event) in recordEvents.enumerated() {
                let expected = index + 1
                guard event.sequence == expected else {
                    throw ReconciliationWorkflowError
                        .invalidSequence(
                            recordID: recordID,
                            expected: expected,
                            actual: event.sequence
                        )
                }
                if let previous {
                    guard previous.targetKind == event.targetKind,
                          previous.targetID == event.targetID,
                          previous.occurredAt <= event.occurredAt,
                          (previous.status == .partial
                            || previous.status == .reconciled),
                          event.status == .undone
                            || event.status == .superseded else {
                        throw ReconciliationWorkflowError
                            .invalidTransition(
                                recordID: recordID,
                                from: previous.status,
                                to: event.status
                            )
                    }
                } else {
                    guard event.status == .partial
                            || event.status == .reconciled else {
                        throw ReconciliationWorkflowError
                            .invalidEvent(event.id)
                    }
                }
                previous = event
            }
        }
        let grouped = Dictionary(
            grouping: ordered,
            by: \.recordID
        )
        let firstEvents = Dictionary(
            uniqueKeysWithValues: grouped.compactMap {
                recordID, recordEvents in
                recordEvents.first.map {
                    (recordID, $0)
                }
            }
        )
        var correctedRecordIDs: Set<UUID> = []
        for event in ordered {
            if let originalID = event.correctsRecordID {
                guard let original = firstEvents[originalID],
                      original.targetKind == event.targetKind,
                      original.targetID == event.targetID,
                      correctedRecordIDs.insert(
                          originalID
                      ).inserted else {
                    throw ReconciliationWorkflowError
                        .invalidCorrection(originalID)
                }
            }
            if let replacementID =
                event.replacementRecordID {
                guard let replacement =
                        firstEvents[replacementID],
                      replacement.correctsRecordID
                        == event.recordID,
                      replacement.targetKind
                        == event.targetKind,
                      replacement.targetID
                        == event.targetID else {
                    throw ReconciliationWorkflowError
                        .invalidCorrection(event.recordID)
                }
            }
        }
        self.drafts = drafts.sorted {
            if $0.updatedAt != $1.updatedAt {
                return $0.updatedAt < $1.updatedAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
        self.events = ordered
    }

    public func status(for id: UUID) -> ReconciliationStatus? {
        if drafts.contains(where: { $0.id == id }) {
            return .draft
        }
        return latestEvent(for: id)?.status
    }

    public func firstEvent(
        for recordID: UUID
    ) -> ReconciliationWorkflowEvent? {
        events.first { $0.recordID == recordID }
    }

    public func latestEvent(
        for recordID: UUID
    ) -> ReconciliationWorkflowEvent? {
        events.last { $0.recordID == recordID }
    }

    public func appending(
        _ event: ReconciliationWorkflowEvent,
        removingDraftID: UUID? = nil
    ) throws -> Self {
        try Self(
            drafts: drafts.filter { $0.id != removingDraftID },
            events: events + [event]
        )
    }

    public func saving(_ draft: ReconciliationDraft) throws -> Self {
        try Self(
            drafts: drafts.filter { $0.id != draft.id } + [draft],
            events: events
        )
    }

    public func markingUndone(
        recordID: UUID,
        sourceLedgerRevision: Int,
        resultLedgerRevision: Int,
        occurredAt: Date
    ) throws -> Self {
        guard let previous = latestEvent(for: recordID) else {
            throw ReconciliationWorkflowError
                .missingRecord(recordID)
        }
        guard previous.status == .partial
                || previous.status == .reconciled else {
            throw ReconciliationWorkflowError
                .invalidTransition(
                    recordID: recordID,
                    from: previous.status,
                    to: .undone
                )
        }
        return try appending(ReconciliationWorkflowEvent(
            recordID: recordID,
            targetKind: previous.targetKind,
            targetID: previous.targetID,
            sequence: previous.sequence + 1,
            status: .undone,
            blockingScopes: [],
            sourceLedgerRevision: sourceLedgerRevision,
            resultLedgerRevision: resultLedgerRevision,
            occurredAt: occurredAt
        ))
    }

    public func markingSuperseded(
        recordID: UUID,
        replacementRecordID: UUID,
        sourceLedgerRevision: Int,
        resultLedgerRevision: Int,
        occurredAt: Date
    ) throws -> Self {
        guard let previous = latestEvent(for: recordID),
              let replacement = firstEvent(
                  for: replacementRecordID
              ),
              replacement.correctsRecordID == recordID,
              replacement.targetKind == previous.targetKind,
              replacement.targetID == previous.targetID else {
            throw ReconciliationWorkflowError
                .invalidCorrection(recordID)
        }
        guard previous.status == .partial
                || previous.status == .reconciled else {
            throw ReconciliationWorkflowError
                .invalidTransition(
                    recordID: recordID,
                    from: previous.status,
                    to: .superseded
                )
        }
        return try appending(ReconciliationWorkflowEvent(
            recordID: recordID,
            targetKind: previous.targetKind,
            targetID: previous.targetID,
            sequence: previous.sequence + 1,
            status: .superseded,
            blockingScopes: [],
            sourceLedgerRevision: sourceLedgerRevision,
            resultLedgerRevision: resultLedgerRevision,
            occurredAt: occurredAt,
            replacementRecordID: replacementRecordID
        ))
    }

    private enum CodingKeys: String, CodingKey {
        case drafts, events
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            drafts: prismDecodeBoundedArray(
                ReconciliationDraft.self,
                from: container,
                forKey: .drafts,
                maximumCount: Self.maximumDraftCount,
                description:
                    "Reconciliation drafts exceed their limit."
            ),
            events: prismDecodeBoundedArray(
                ReconciliationWorkflowEvent.self,
                from: container,
                forKey: .events,
                maximumCount: Self.maximumEventCount,
                description:
                    "Reconciliation workflow events exceed their limit."
            )
        )
    }

    private static func eventPrecedes(
        _ lhs: ReconciliationWorkflowEvent,
        _ rhs: ReconciliationWorkflowEvent
    ) -> Bool {
        if lhs.recordID != rhs.recordID {
            return lhs.recordID.uuidString < rhs.recordID.uuidString
        }
        if lhs.sequence != rhs.sequence {
            return lhs.sequence < rhs.sequence
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

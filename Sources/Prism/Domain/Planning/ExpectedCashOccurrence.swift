import Foundation

public enum ExpectedCashOccurrenceStatus:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case futurePending
    case dueConfirmation
    case occurred
    case skipped
    case rescheduled
}

public enum ExpectedCashOccurrenceError:
    Error,
    Equatable,
    Sendable
{
    case invalidTimestamp
    case invalidTransition
    case missingOccurrence(UUID)
    case duplicateOccurrence(UUID)
    case duplicateSchedule
    case duplicateTransition(UUID)
    case invalidRelationship(UUID)
    case expansionLimitExceeded
    case historyLimitExceeded
}

public struct ExpectedCashOccurrence:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let eventID: UUID
    public let eventVersionID: UUID
    public let scheduledDate: FinancialDate
    public let accountID: UUID?
    public let reschedulesOccurrenceID: UUID?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        eventID: UUID,
        eventVersionID: UUID,
        scheduledDate: FinancialDate,
        accountID: UUID?,
        reschedulesOccurrenceID: UUID? = nil,
        createdAt: Date
    ) throws {
        let milliseconds = (
            createdAt.timeIntervalSince1970 * 1_000
        ).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(
                  exactly: milliseconds
              ),
              reschedulesOccurrenceID != id else {
            throw ExpectedCashOccurrenceError
                .invalidTimestamp
        }
        self.id = id
        self.eventID = eventID
        self.eventVersionID = eventVersionID
        self.scheduledDate = scheduledDate
        self.accountID = accountID
        self.reschedulesOccurrenceID =
            reschedulesOccurrenceID
        self.createdAt = Date(
            timeIntervalSince1970:
                Double(canonicalMilliseconds) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, eventID, eventVersionID
        case scheduledDate, accountID
        case reschedulesOccurrenceID, createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            eventID: container.decode(
                UUID.self,
                forKey: .eventID
            ),
            eventVersionID: container.decode(
                UUID.self,
                forKey: .eventVersionID
            ),
            scheduledDate: container.decode(
                FinancialDate.self,
                forKey: .scheduledDate
            ),
            accountID: container.decodeIfPresent(
                UUID.self,
                forKey: .accountID
            ),
            reschedulesOccurrenceID:
                container.decodeIfPresent(
                    UUID.self,
                    forKey:
                        .reschedulesOccurrenceID
                ),
            createdAt: container.decode(
                Date.self,
                forKey: .createdAt
            )
        )
    }
}

public struct ExpectedCashOccurrenceTransition:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let occurrenceID: UUID
    public let status: ExpectedCashOccurrenceStatus
    public let replacementOccurrenceID: UUID?
    public let occurredAt: Date

    public init(
        id: UUID = UUID(),
        occurrenceID: UUID,
        status: ExpectedCashOccurrenceStatus,
        replacementOccurrenceID: UUID? = nil,
        occurredAt: Date
    ) throws {
        guard status == .occurred
                || status == .skipped
                || status == .rescheduled,
              (status == .rescheduled)
                == (replacementOccurrenceID != nil),
              replacementOccurrenceID != occurrenceID else {
            throw ExpectedCashOccurrenceError
                .invalidTransition
        }
        let milliseconds = (
            occurredAt.timeIntervalSince1970 * 1_000
        ).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(
                  exactly: milliseconds
              ) else {
            throw ExpectedCashOccurrenceError
                .invalidTimestamp
        }
        self.id = id
        self.occurrenceID = occurrenceID
        self.status = status
        self.replacementOccurrenceID =
            replacementOccurrenceID
        self.occurredAt = Date(
            timeIntervalSince1970:
                Double(canonicalMilliseconds) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, occurrenceID, status
        case replacementOccurrenceID, occurredAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            occurrenceID: container.decode(
                UUID.self,
                forKey: .occurrenceID
            ),
            status: container.decode(
                ExpectedCashOccurrenceStatus.self,
                forKey: .status
            ),
            replacementOccurrenceID:
                container.decodeIfPresent(
                    UUID.self,
                    forKey:
                        .replacementOccurrenceID
                ),
            occurredAt: container.decode(
                Date.self,
                forKey: .occurredAt
            )
        )
    }
}

public struct ExpectedCashOccurrenceHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumOccurrenceCount = 20_000
    public static let maximumTransitionCount = 20_000
    public static let maximumExpandedPerEvent = 1_000
    public static let empty =
        try! ExpectedCashOccurrenceHistory()

    public let occurrences: [ExpectedCashOccurrence]
    public let transitions:
        [ExpectedCashOccurrenceTransition]

    public init(
        occurrences: [ExpectedCashOccurrence] = [],
        transitions:
            [ExpectedCashOccurrenceTransition] = []
    ) throws {
        guard occurrences.count
                <= Self.maximumOccurrenceCount,
              transitions.count
                <= Self.maximumTransitionCount else {
            throw ExpectedCashOccurrenceError
                .historyLimitExceeded
        }
        guard Set(occurrences.map(\.id)).count
                == occurrences.count else {
            throw ExpectedCashOccurrenceError
                .duplicateOccurrence(
                    occurrences.first!.id
                )
        }
        let scheduleKeys = occurrences.map {
            ExpectedCashOccurrenceScheduleKey(
                eventVersionID: $0.eventVersionID,
                scheduledDate: $0.scheduledDate
            )
        }
        guard Set(scheduleKeys).count
                == scheduleKeys.count else {
            throw ExpectedCashOccurrenceError
                .duplicateSchedule
        }
        guard Set(transitions.map(\.id)).count
                == transitions.count,
              Set(transitions.map(\.occurrenceID)).count
                == transitions.count else {
            throw ExpectedCashOccurrenceError
                .duplicateTransition(
                    transitions.first!.id
                )
        }
        let byID = Dictionary(
            uniqueKeysWithValues:
                occurrences.map { ($0.id, $0) }
        )
        for transition in transitions {
            guard let source =
                    byID[transition.occurrenceID] else {
                throw ExpectedCashOccurrenceError
                    .invalidRelationship(transition.id)
            }
            let replacementIsValid: Bool
            if let replacementID =
                transition.replacementOccurrenceID,
               let replacement = byID[replacementID] {
                replacementIsValid =
                    replacement.reschedulesOccurrenceID
                        == source.id
                    && replacement.eventID
                        == source.eventID
            } else {
                replacementIsValid =
                    transition.replacementOccurrenceID
                        == nil
            }
            guard replacementIsValid else {
                throw ExpectedCashOccurrenceError
                    .invalidRelationship(transition.id)
            }
        }
        for occurrence in occurrences {
            if let sourceID =
                occurrence.reschedulesOccurrenceID {
                guard let source = byID[sourceID],
                      source.eventID
                        == occurrence.eventID else {
                    throw ExpectedCashOccurrenceError
                        .invalidRelationship(
                            occurrence.id
                        )
                }
            }
        }
        self.occurrences = occurrences.sorted {
            if $0.scheduledDate
                != $1.scheduledDate {
                return expectedCashDateKey(
                    $0.scheduledDate
                ) < expectedCashDateKey(
                    $1.scheduledDate
                )
            }
            return $0.id.uuidString
                < $1.id.uuidString
        }
        self.transitions = transitions.sorted {
            if $0.occurredAt != $1.occurredAt {
                return $0.occurredAt < $1.occurredAt
            }
            return $0.id.uuidString
                < $1.id.uuidString
        }
    }

    public func status(
        for occurrence: ExpectedCashOccurrence,
        on analysisDate: FinancialDate
    ) -> ExpectedCashOccurrenceStatus {
        if let transition = transitions.first(
            where: {
                $0.occurrenceID == occurrence.id
            }
        ) {
            return transition.status
        }
        return occurrence.scheduledDate.isAfter(
            analysisDate
        ) ? .futurePending : .dueConfirmation
    }

    public func refreshing(
        eventHistory: ExpectedCashEventHistory,
        analysisDate: FinancialDate,
        horizonDays: Int,
        createdAt: Date
    ) throws -> Self {
        guard let horizon =
                ExpectedCashOccurrenceDateMath.addingDays(
                    horizonDays,
                    to: analysisDate
                ) else {
            throw ExpectedCashOccurrenceError
                .expansionLimitExceeded
        }
        var values = occurrences
        var keys = Set(values.map {
            ExpectedCashOccurrenceScheduleKey(
                eventVersionID: $0.eventVersionID,
                scheduledDate: $0.scheduledDate
            )
        })
        for event in eventHistory.latest {
            let dates = try
                ExpectedCashOccurrenceDateMath
                    .dates(
                        for: event,
                        from: analysisDate,
                        through: horizon
                    )
            for date in dates {
                let key =
                    ExpectedCashOccurrenceScheduleKey(
                        eventVersionID: event.id,
                        scheduledDate: date
                    )
                guard keys.insert(key).inserted else {
                    continue
                }
                values.append(
                    try ExpectedCashOccurrence(
                        eventID: event.eventID,
                        eventVersionID: event.id,
                        scheduledDate: date,
                        accountID: event.accountID,
                        createdAt: createdAt
                    )
                )
            }
        }
        return try Self(
            occurrences: values,
            transitions: transitions
        )
    }

    public func resolving(
        occurrenceID: UUID,
        as status: ExpectedCashOccurrenceStatus,
        rescheduledTo newDate: FinancialDate? = nil,
        eventHistory: ExpectedCashEventHistory,
        at occurredAt: Date
    ) throws -> Self {
        guard let occurrence = occurrences.first(
            where: { $0.id == occurrenceID }
        ) else {
            throw ExpectedCashOccurrenceError
                .missingOccurrence(occurrenceID)
        }
        guard !transitions.contains(where: {
            $0.occurrenceID == occurrenceID
        }) else {
            throw ExpectedCashOccurrenceError
                .duplicateTransition(occurrenceID)
        }
        guard let event = eventHistory.versions.first(
            where: {
                $0.id == occurrence.eventVersionID
            }
        ) else {
            throw ExpectedCashOccurrenceError
                .invalidRelationship(occurrenceID)
        }
        var values = occurrences
        let replacement: ExpectedCashOccurrence?
        if status == .rescheduled {
            guard let newDate,
                  newDate != occurrence.scheduledDate else {
                throw ExpectedCashOccurrenceError
                    .invalidTransition
            }
            let created = try ExpectedCashOccurrence(
                eventID: occurrence.eventID,
                eventVersionID: event.id,
                scheduledDate: newDate,
                accountID: event.accountID,
                reschedulesOccurrenceID:
                    occurrence.id,
                createdAt: occurredAt
            )
            values.append(created)
            replacement = created
        } else {
            guard newDate == nil else {
                throw ExpectedCashOccurrenceError
                    .invalidTransition
            }
            replacement = nil
        }
        let transition =
            try ExpectedCashOccurrenceTransition(
                occurrenceID: occurrence.id,
                status: status,
                replacementOccurrenceID:
                    replacement?.id,
                occurredAt: occurredAt
            )
        return try Self(
            occurrences: values,
            transitions: transitions + [transition]
        )
    }

    private enum CodingKeys: String, CodingKey {
        case occurrences, transitions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            occurrences: prismDecodeBoundedArray(
                ExpectedCashOccurrence.self,
                from: container,
                forKey: .occurrences,
                maximumCount:
                    Self.maximumOccurrenceCount,
                description:
                    "Expected cash occurrences exceed their limit."
            ),
            transitions: prismDecodeBoundedArray(
                ExpectedCashOccurrenceTransition.self,
                from: container,
                forKey: .transitions,
                maximumCount:
                    Self.maximumTransitionCount,
                description:
                    "Expected cash occurrence transitions exceed their limit."
            )
        )
    }
}

private struct ExpectedCashOccurrenceScheduleKey:
    Hashable
{
    let eventVersionID: UUID
    let scheduledDate: FinancialDate
}

private enum ExpectedCashOccurrenceDateMath {
    static func dates(
        for event: ExpectedCashEventVersion,
        from lowerBound: FinancialDate,
        through upperBound: FinancialDate
    ) throws -> [FinancialDate] {
        let effectiveUpper: FinancialDate
        if let end = event.recurrence?.endDate,
           end.isAfter(upperBound) == false {
            effectiveUpper = end
        } else {
            effectiveUpper = upperBound
        }
        if event.recurrence == nil {
            return !event.occurrenceDate
                    .isAfter(effectiveUpper)
                && (event.occurrenceDate
                    .isAfter(lowerBound)
                    || event.occurrenceDate
                        == lowerBound)
                ? [event.occurrenceDate] : []
        }
        var result: [FinancialDate] = []
        var index = firstLikelyIndex(
            event: event,
            lowerBound: lowerBound
        )
        while result.count
                <= ExpectedCashOccurrenceHistory
                    .maximumExpandedPerEvent {
            guard let candidate =
                    date(for: event, index: index)
            else {
                break
            }
            if candidate.isAfter(effectiveUpper) {
                break
            }
            if candidate.isAfter(lowerBound)
                || candidate == lowerBound {
                result.append(candidate)
            }
            index += 1
        }
        guard result.count
                <= ExpectedCashOccurrenceHistory
                    .maximumExpandedPerEvent else {
            throw ExpectedCashOccurrenceError
                .expansionLimitExceeded
        }
        return result
    }

    static func addingDays(
        _ days: Int,
        to date: FinancialDate
    ) -> FinancialDate? {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let value = calendar.date(
            byAdding: .day,
            value: days,
            to: date.utcStartDate
        ),
        let components =
            BusinessDateValidator.supportedComponents(
                for: value,
                calendar: calendar
            ) else {
            return nil
        }
        return try? FinancialDate(
            year: components.year,
            month: components.month,
            day: components.day
        )
    }

    private static func firstLikelyIndex(
        event: ExpectedCashEventVersion,
        lowerBound: FinancialDate
    ) -> Int {
        guard let recurrence = event.recurrence,
              event.occurrenceDate.isAfter(
                lowerBound
              ) == false else {
            return 0
        }
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        switch recurrence.frequency {
        case .weekly:
            let days = calendar.dateComponents(
                [.day],
                from: event.occurrenceDate.utcStartDate,
                to: lowerBound.utcStartDate
            ).day ?? 0
            return max(
                0,
                days / (7 * recurrence.interval)
            )
        case .monthly, .quarterly, .yearly:
            let months = calendar.dateComponents(
                [.month],
                from: event.occurrenceDate.utcStartDate,
                to: lowerBound.utcStartDate
            ).month ?? 0
            let step: Int
            switch recurrence.frequency {
            case .monthly:
                step = recurrence.interval
            case .quarterly:
                step = 3 * recurrence.interval
            case .yearly:
                step = 12 * recurrence.interval
            case .weekly:
                step = 1
            }
            return max(0, months / step)
        }
    }

    private static func date(
        for event: ExpectedCashEventVersion,
        index: Int
    ) -> FinancialDate? {
        guard let recurrence = event.recurrence else {
            return index == 0
                ? event.occurrenceDate : nil
        }
        switch recurrence.frequency {
        case .weekly:
            return addingDays(
                index * recurrence.interval * 7,
                to: event.occurrenceDate
            )
        case .monthly:
            return addingMonths(
                index * recurrence.interval,
                to: event.occurrenceDate
            )
        case .quarterly:
            return addingMonths(
                index * recurrence.interval * 3,
                to: event.occurrenceDate
            )
        case .yearly:
            return addingMonths(
                index * recurrence.interval * 12,
                to: event.occurrenceDate
            )
        }
    }

    private static func addingMonths(
        _ months: Int,
        to date: FinancialDate
    ) -> FinancialDate? {
        let zeroBased =
            date.year * 12 + date.month - 1 + months
        let year = zeroBased / 12
        let month = zeroBased % 12 + 1
        guard FinancialDate.supportedYearRange
                .contains(year) else {
            return nil
        }
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let monthStart = calendar.date(
            from: DateComponents(
                year: year,
                month: month,
                day: 1
            )
        ),
        let range = calendar.range(
            of: .day,
            in: .month,
            for: monthStart
        ) else {
            return nil
        }
        return try? FinancialDate(
            year: year,
            month: month,
            day: min(date.day, range.count)
        )
    }
}

private func expectedCashDateKey(
    _ date: FinancialDate
) -> Int {
    date.year * 10_000 + date.month * 100 + date.day
}

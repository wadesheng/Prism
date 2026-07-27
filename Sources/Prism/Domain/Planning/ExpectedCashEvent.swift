import Foundation

public enum ExpectedCashEventDirection:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case inflow
    case outflow
}

public enum ExpectedCashEventNecessity:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case necessary
    case optional
}

public enum ExpectedCashRecurrenceFrequency:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case weekly
    case monthly
    case quarterly
    case yearly
}

public struct ExpectedCashRecurrenceRule:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumInterval = 52

    public let frequency:
        ExpectedCashRecurrenceFrequency
    public let interval: Int
    public let endDate: FinancialDate?

    public init(
        frequency: ExpectedCashRecurrenceFrequency,
        interval: Int = 1,
        endDate: FinancialDate? = nil
    ) throws {
        guard (1...Self.maximumInterval)
                .contains(interval) else {
            throw ExpectedCashEventError
                .invalidRecurrence
        }
        self.frequency = frequency
        self.interval = interval
        self.endDate = endDate
    }

    private enum CodingKeys: String, CodingKey {
        case frequency, interval, endDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            frequency: container.decode(
                ExpectedCashRecurrenceFrequency.self,
                forKey: .frequency
            ),
            interval: container.decode(
                Int.self,
                forKey: .interval
            ),
            endDate: container.decodeIfPresent(
                FinancialDate.self,
                forKey: .endDate
            )
        )
    }
}

public enum ExpectedCashEventError:
    Error,
    Equatable,
    Sendable
{
    case invalidName
    case invalidAmount
    case invalidVersion
    case invalidTimestamp
    case invalidRecurrence
    case duplicateVersion(UUID)
    case invalidVersionSequence(UUID)
    case historyLimitExceeded
}

public struct ExpectedCashAmountRange:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let minimum: Money
    public let maximum: Money

    public init(
        minimum: Money,
        maximum: Money
    ) throws {
        guard minimum.currency == maximum.currency,
              minimum.amount >= .zero,
              maximum.amount > .zero,
              minimum.amount <= maximum.amount else {
            throw ExpectedCashEventError.invalidAmount
        }
        self.minimum = minimum
        self.maximum = maximum
    }

    public init(_ amount: Money) throws {
        try self.init(minimum: amount, maximum: amount)
    }

    private enum CodingKeys: String, CodingKey {
        case minimum
        case maximum
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            minimum: container.decode(
                Money.self,
                forKey: .minimum
            ),
            maximum: container.decode(
                Money.self,
                forKey: .maximum
            )
        )
    }
}

public struct ExpectedCashEventVersion:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let eventID: UUID
    public let version: Int
    public let name: String
    public let direction: ExpectedCashEventDirection
    public let amount: ExpectedCashAmountRange
    public let occurrenceDate: FinancialDate
    public let necessity: ExpectedCashEventNecessity
    public let recurrence:
        ExpectedCashRecurrenceRule?
    public let accountID: UUID?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        eventID: UUID = UUID(),
        version: Int,
        name: String,
        direction: ExpectedCashEventDirection,
        amount: ExpectedCashAmountRange,
        occurrenceDate: FinancialDate,
        necessity: ExpectedCashEventNecessity,
        recurrence:
            ExpectedCashRecurrenceRule? = nil,
        accountID: UUID? = nil,
        createdAt: Date
    ) throws {
        let name = normalizedLedgerName(name)
        guard !name.isEmpty,
              name.utf8.count <= 200,
              name.rangeOfCharacter(
                  from: .controlCharacters
              ) == nil else {
            throw ExpectedCashEventError.invalidName
        }
        guard version > 0 else {
            throw ExpectedCashEventError.invalidVersion
        }
        if let endDate = recurrence?.endDate,
           endDate.isAfter(occurrenceDate) == false,
           endDate != occurrenceDate {
            throw ExpectedCashEventError
                .invalidRecurrence
        }
        let milliseconds = (
            createdAt.timeIntervalSince1970 * 1_000
        ).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(
                  exactly: milliseconds
              ) else {
            throw ExpectedCashEventError.invalidTimestamp
        }
        self.id = id
        self.eventID = eventID
        self.version = version
        self.name = name
        self.direction = direction
        self.amount = amount
        self.occurrenceDate = occurrenceDate
        self.necessity = necessity
        self.recurrence = recurrence
        self.accountID = accountID
        self.createdAt = Date(
            timeIntervalSince1970:
                Double(canonicalMilliseconds) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case eventID
        case version
        case name
        case direction
        case amount
        case occurrenceDate
        case necessity
        case recurrence
        case accountID
        case createdAt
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
            version: container.decode(
                Int.self,
                forKey: .version
            ),
            name: container.decode(
                String.self,
                forKey: .name
            ),
            direction: container.decode(
                ExpectedCashEventDirection.self,
                forKey: .direction
            ),
            amount: container.decode(
                ExpectedCashAmountRange.self,
                forKey: .amount
            ),
            occurrenceDate: container.decode(
                FinancialDate.self,
                forKey: .occurrenceDate
            ),
            necessity: container.decode(
                ExpectedCashEventNecessity.self,
                forKey: .necessity
            ),
            recurrence: container.decodeIfPresent(
                ExpectedCashRecurrenceRule.self,
                forKey: .recurrence
            ),
            accountID: container.decodeIfPresent(
                UUID.self,
                forKey: .accountID
            ),
            createdAt: container.decode(
                Date.self,
                forKey: .createdAt
            )
        )
    }
}

public struct ExpectedCashEventHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumVersionCount = 5_000
    public static let maximumEventCount = 1_000
    public static let empty =
        try! ExpectedCashEventHistory()

    public let versions: [ExpectedCashEventVersion]

    public init(
        versions: [ExpectedCashEventVersion] = []
    ) throws {
        guard versions.count <= Self.maximumVersionCount,
              Set(versions.map(\.eventID)).count
                <= Self.maximumEventCount else {
            throw ExpectedCashEventError.historyLimitExceeded
        }
        guard Set(versions.map(\.id)).count
                == versions.count else {
            throw ExpectedCashEventError.duplicateVersion(
                versions.first!.id
            )
        }
        for (eventID, values) in Dictionary(
            grouping: versions,
            by: \.eventID
        ) {
            let ordered = values.sorted {
                $0.version < $1.version
            }
            for (index, value) in ordered.enumerated() {
                guard value.version == index + 1,
                      index == 0
                        || ordered[index - 1].createdAt
                            < value.createdAt else {
                    throw ExpectedCashEventError
                        .invalidVersionSequence(eventID)
                }
            }
        }
        self.versions = versions.sorted {
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    public var latest: [ExpectedCashEventVersion] {
        Dictionary(grouping: versions, by: \.eventID)
            .compactMap {
                $0.value.max {
                    $0.version < $1.version
                }
            }.sorted {
                if $0.occurrenceDate
                    != $1.occurrenceDate {
                    return cashEventDateKey(
                        $0.occurrenceDate
                    ) < cashEventDateKey(
                        $1.occurrenceDate
                    )
                }
                return $0.eventID.uuidString
                    < $1.eventID.uuidString
            }
    }

    public func appending(
        _ version: ExpectedCashEventVersion
    ) throws -> Self {
        try Self(versions: versions + [version])
    }

    public func nextVersion(
        eventID: UUID
    ) -> Int {
        (versions.filter { $0.eventID == eventID }
            .map(\.version).max() ?? 0) + 1
    }

    private enum CodingKeys: String, CodingKey {
        case versions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            versions: prismDecodeBoundedArray(
                ExpectedCashEventVersion.self,
                from: container,
                forKey: .versions,
                maximumCount: Self.maximumVersionCount,
                description:
                    "Expected cash event history exceeds its limit."
            )
        )
    }
}

private func cashEventDateKey(
    _ date: FinancialDate
) -> Int {
    date.year * 10_000 + date.month * 100 + date.day
}

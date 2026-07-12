import Foundation

public enum ValuationMethod: String, CaseIterable, Codable, Hashable, Sendable {
    case marketPrice
    case manual
    case appraisal
}

public enum ValuationError: Error, Equatable, Sendable {
    case invalidSource
    case invalidDate
    case invalidNote
}

public struct Valuation: Codable, Hashable, Sendable {
    public let id: UUID
    public let assetID: UUID
    public let value: Money
    public let asOf: Date
    public let source: String
    public let method: ValuationMethod
    public let note: String?

    public init(
        id: UUID = UUID(),
        assetID: UUID,
        value: Money,
        asOf: Date,
        source: String,
        method: ValuationMethod,
        note: String? = nil
    ) throws {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValuationError.invalidSource
        }
        guard asOf.timeIntervalSinceReferenceDate.isFinite else {
            throw ValuationError.invalidDate
        }
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNote = trimmedNote.flatMap { $0.isEmpty ? nil : $0 }
        guard normalizedNote?.utf8.count ?? 0 <= 4_096 else {
            throw ValuationError.invalidNote
        }

        self.id = id
        self.assetID = assetID
        self.value = value
        self.asOf = asOf
        self.source = source
        self.method = method
        self.note = normalizedNote
    }

    private enum CodingKeys: String, CodingKey {
        case id, assetID, value, asOf, source, method, note
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            assetID: container.decode(UUID.self, forKey: .assetID),
            value: container.decode(Money.self, forKey: .value),
            asOf: container.decode(Date.self, forKey: .asOf),
            source: container.decode(String.self, forKey: .source),
            method: container.decode(ValuationMethod.self, forKey: .method),
            note: container.decodeIfPresent(String.self, forKey: .note)
        )
    }
}

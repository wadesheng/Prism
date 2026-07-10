import Foundation

public enum ValuationMethod: String, CaseIterable, Codable, Hashable, Sendable {
    case marketPrice
    case manual
    case appraisal
}

public struct Valuation: Codable, Hashable, Sendable {
    public let id: UUID
    public let assetID: UUID
    public let value: Money
    public let asOf: Date
    public let source: String
    public let method: ValuationMethod

    public init(
        id: UUID = UUID(),
        assetID: UUID,
        value: Money,
        asOf: Date,
        source: String,
        method: ValuationMethod
    ) {
        self.id = id
        self.assetID = assetID
        self.value = value
        self.asOf = asOf
        self.source = source
        self.method = method
    }
}

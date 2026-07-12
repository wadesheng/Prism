import Foundation

struct AssetValuationHistoryRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let value: Money
    let asOf: Date
    let source: String
    let method: ValuationMethod
    let note: String?
}

enum AssetValuationHistoryPresentation {
    static func build(
        assetID: UUID,
        valuations: [Valuation]
    ) -> [AssetValuationHistoryRow] {
        valuations
            .filter { $0.assetID == assetID }
            .sorted {
                if $0.asOf != $1.asOf {
                    return $0.asOf > $1.asOf
                }
                return $0.id.uuidString < $1.id.uuidString
            }
            .map {
                AssetValuationHistoryRow(
                    id: $0.id,
                    value: $0.value,
                    asOf: $0.asOf,
                    source: $0.source,
                    method: $0.method,
                    note: $0.note
                )
            }
    }
}

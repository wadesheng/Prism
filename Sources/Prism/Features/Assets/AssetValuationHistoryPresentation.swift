import Foundation

extension ValuationMethod {
    var displayName: String {
        switch self {
        case .marketPrice: "市场价格"
        case .manual: "手工录入"
        case .appraisal: "评估值"
        }
    }
}

struct AssetValuationHistoryRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let value: Money
    let asOf: Date
    let source: String
    let method: ValuationMethod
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
                    method: $0.method
                )
            }
    }
}

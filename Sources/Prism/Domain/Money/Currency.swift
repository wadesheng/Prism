public enum Currency: String, CaseIterable, Codable, Hashable, Sendable {
    case cny = "CNY"
    case hkd = "HKD"
    case usd = "USD"

    public var isoCode: String {
        rawValue
    }

    public var symbol: String {
        switch self {
        case .cny:
            "¥"
        case .hkd:
            "HK$"
        case .usd:
            "$"
        }
    }

    public var fractionDigits: Int {
        2
    }
}

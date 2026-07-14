import Foundation

enum ReadableLedgerExportError: Error, Equatable, Sendable {
    case unsupportedFormat(String)
    case unsupportedVersion(Int)
    case invalidExportDate
    case invalidUTF8
    case exportTooLarge(maximumBytes: Int)
}

struct ReadableLedgerExportEnvelope: Codable, Equatable, Sendable {
    static let formatIdentifier = "Prism Readable Ledger Export"
    static let currentVersion = 2

    let format: String
    let formatVersion: Int
    let exportedAt: Date
    let snapshot: LedgerSnapshot
    let advisorReportHistory: AdvisorReportHistoryExportEnvelope

    init(
        snapshot: LedgerSnapshot,
        advisorReportHistory: [AdvisorReportHistoryRecord],
        exportedAt: Date
    ) throws {
        self.format = Self.formatIdentifier
        self.formatVersion = Self.currentVersion
        self.exportedAt = try Self.canonicalDate(exportedAt)
        self.snapshot = snapshot
        self.advisorReportHistory = try AdvisorReportHistoryExportEnvelope(
            records: advisorReportHistory,
            exportedAt: exportedAt
        )
    }

    private enum CodingKeys: String, CodingKey {
        case format, formatVersion, exportedAt, snapshot, advisorReportHistory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let format = try container.decode(String.self, forKey: .format)
        guard format == Self.formatIdentifier else {
            throw ReadableLedgerExportError.unsupportedFormat(format)
        }
        let version = try container.decode(Int.self, forKey: .formatVersion)
        guard version == Self.currentVersion else {
            throw ReadableLedgerExportError.unsupportedVersion(version)
        }
        self.format = format
        self.formatVersion = version
        self.exportedAt = try Self.canonicalDate(
            container.decode(Date.self, forKey: .exportedAt)
        )
        self.snapshot = try container.decode(LedgerSnapshot.self, forKey: .snapshot)
        self.advisorReportHistory = try container.decode(
            AdvisorReportHistoryExportEnvelope.self,
            forKey: .advisorReportHistory
        )
        guard advisorReportHistory.exportedAt == exportedAt else {
            throw ReadableLedgerExportError.invalidExportDate
        }
    }

    private static func canonicalDate(_ date: Date) throws -> Date {
        let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite,
              let value = Int64(exactly: milliseconds) else {
            throw ReadableLedgerExportError.invalidExportDate
        }
        return Date(timeIntervalSince1970: Double(value) / 1_000)
    }
}

struct ReadableLedgerExportService: Sendable {
    static let csvHeaders = [
        "recordType", "id", "parentId", "name", "subtype", "market",
        "currency", "amount", "quantity", "costBasis", "asOf", "source",
        "method", "liquidity", "annualInterestRate", "monthlyPayment",
        "dueDate", "isArchived", "institutionId", "accountId", "purpose",
        "accessibility", "targetCashCeiling", "sourceAccountId",
        "destinationAccountId", "sentCurrency", "sentAmount", "receivedCurrency",
        "receivedAmount", "isVoided", "detailsJSON"
    ]

    func json(
        snapshot: LedgerSnapshot,
        advisorReportHistory: [AdvisorReportHistoryRecord],
        exportedAt: Date
    ) throws -> Data {
        let encoder = Self.jsonEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(
            ReadableLedgerExportEnvelope(
                snapshot: snapshot,
                advisorReportHistory: advisorReportHistory,
                exportedAt: exportedAt
            )
        )
        guard data.count <= AdvisorReportExportService.maximumHistoryBytes else {
            throw ReadableLedgerExportError.exportTooLarge(
                maximumBytes: AdvisorReportExportService.maximumHistoryBytes
            )
        }
        return data
    }

    func decodeJSON(_ data: Data) throws -> ReadableLedgerExportEnvelope {
        try Self.jsonDecoder().decode(ReadableLedgerExportEnvelope.self, from: data)
    }

    func decodeSnapshotJSON(_ data: Data) throws -> LedgerSnapshot {
        try Self.jsonDecoder().decode(LedgerSnapshot.self, from: data)
    }

    func csv(snapshot: LedgerSnapshot) throws -> Data {
        var rows = [Self.csvHeaders]
        for institution in snapshot.institutions.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "institution",
                "id": institution.id.uuidString,
                "name": institution.name,
                "isArchived": String(institution.isArchived),
            ]))
        }
        for account in snapshot.accounts.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "account",
                "id": account.id.uuidString,
                "name": account.name,
                "subtype": account.type.rawValue,
                "currency": account.baseCurrency.rawValue,
                "isArchived": String(account.isArchived),
                "institutionId": account.institutionID?.uuidString ?? "",
                "purpose": account.purpose.rawValue,
                "accessibility": account.accessibility.rawValue,
                "targetCashCeiling": account.targetCashCeiling.map(Self.money) ?? "",
            ]))
        }
        for asset in snapshot.portfolio.assets.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "asset",
                "id": asset.id.uuidString,
                "name": asset.name,
                "subtype": asset.category.rawValue,
                "market": asset.market.rawValue,
                "currency": asset.currency.rawValue,
                "quantity": asset.quantity.map(Self.decimal) ?? "",
                "costBasis": asset.costBasis.map(Self.money) ?? "",
                "liquidity": asset.liquidity.rawValue,
                "isArchived": String(asset.isArchived),
                "accountId": asset.accountID?.uuidString ?? "",
            ]))
        }
        for valuation in snapshot.portfolio.valuations.sorted(by: Self.sortValuations) {
            rows.append(Self.row([
                "recordType": "valuation",
                "id": valuation.id.uuidString,
                "parentId": valuation.assetID.uuidString,
                "currency": valuation.value.currency.rawValue,
                "amount": Self.money(valuation.value),
                "asOf": Self.timestamp(valuation.asOf),
                "source": valuation.source,
                "method": valuation.method.rawValue,
            ]))
        }
        for liability in snapshot.portfolio.liabilities.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "liability",
                "id": liability.id.uuidString,
                "name": liability.name,
                "subtype": liability.kind.rawValue,
                "currency": liability.balance.currency.rawValue,
                "amount": Self.money(liability.balance),
                "annualInterestRate": Self.decimal(liability.annualInterestRate),
                "monthlyPayment": liability.monthlyPayment.map(Self.money) ?? "",
                "dueDate": liability.dueDate.map(Self.timestamp) ?? "",
                "isArchived": String(liability.isArchived),
            ]))
        }
        for transfer in snapshot.transfers.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "transfer",
                "id": transfer.id.uuidString,
                "asOf": Self.financialDate(transfer.date),
                "sourceAccountId": transfer.sourceAccountID.uuidString,
                "destinationAccountId": transfer.destinationAccountID.uuidString,
                "sentCurrency": transfer.sentAmount.currency.rawValue,
                "sentAmount": Self.money(transfer.sentAmount),
                "receivedCurrency": transfer.receivedAmount.currency.rawValue,
                "receivedAmount": Self.money(transfer.receivedAmount),
                "isVoided": String(transfer.isVoided),
            ]))
        }
        let detailsEncoder = Self.jsonEncoder()
        detailsEncoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let snapshotDetailsData = try detailsEncoder.encode(snapshot)
        guard let snapshotDetails = String(data: snapshotDetailsData, encoding: .utf8) else {
            throw ReadableLedgerExportError.invalidUTF8
        }
        rows.append(Self.row([
            "recordType": "completeSnapshot",
            "detailsJSON": snapshotDetails,
        ]))
        let text = rows.map { row in
            row.map { Self.escape(Self.formulaSafe($0)) }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
        guard let data = text.data(using: .utf8) else {
            throw ReadableLedgerExportError.invalidUTF8
        }
        return data
    }

    static func jsonEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(timestamp(date))
        }
        return encoder
    }

    private static func jsonDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = timestampFormatter().date(from: value) else {
                throw ReadableLedgerExportError.invalidExportDate
            }
            return date
        }
        return decoder
    }

    private static func timestamp(_ date: Date) -> String {
        timestampFormatter().string(from: date)
    }

    private static func financialDate(_ date: FinancialDate) -> String {
        String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
    }

    private static func row(_ values: [String: String]) -> [String] {
        csvHeaders.map { values[$0] ?? "" }
    }

    private static func timestampFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }

    private static func money(_ value: Money) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = value.currency.fractionDigits
        formatter.maximumFractionDigits = value.currency.fractionDigits
        return formatter.string(from: NSDecimalNumber(decimal: value.amount))
            ?? decimal(value.amount)
    }

    private static func decimal(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private static func formulaSafe(_ value: String) -> String {
        let significant = value.drop { character in
            character == " " || character == "\t" || character == "\r" || character == "\n"
        }
        guard let first = significant.first, "=+-@".contains(first) else { return value }
        return "'" + value
    }

    private static func escape(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func sortByID<T>(_ lhs: T, _ rhs: T) -> Bool where T: LedgerIdentifiable {
        lhs.id.uuidString < rhs.id.uuidString
    }

    private static func sortValuations(_ lhs: Valuation, _ rhs: Valuation) -> Bool {
        if lhs.assetID != rhs.assetID {
            return lhs.assetID.uuidString < rhs.assetID.uuidString
        }
        if lhs.asOf != rhs.asOf { return lhs.asOf < rhs.asOf }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

private protocol LedgerIdentifiable {
    var id: UUID { get }
}

extension Asset: LedgerIdentifiable {}
extension Institution: LedgerIdentifiable {}
extension Account: LedgerIdentifiable {}
extension Transfer: LedgerIdentifiable {}
extension Liability: LedgerIdentifiable {}

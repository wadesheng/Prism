import Foundation

enum AdvisorReportExportError: Error, Equatable, Sendable {
    case missingPresentation
    case invalidUTF8
    case exportTooLarge(maximumBytes: Int)
    case invalidExportDate
    case unsafeCitationURL
    case invalidHistory
}

enum AdvisorReportExportJSONValue: Codable, Equatable, Sendable {
    case null
    case boolean(Bool)
    case number(Decimal)
    case string(String)
    case array([AdvisorReportExportJSONValue])
    case object([String: AdvisorReportExportJSONValue])

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let decoded = try? value.decode(Bool.self) { self = .boolean(decoded) }
        else if let decoded = try? value.decode(Decimal.self) { self = .number(decoded) }
        else if let decoded = try? value.decode(String.self) { self = .string(decoded) }
        else if let decoded = try? value.decode([AdvisorReportExportJSONValue].self) {
            self = .array(decoded)
        } else {
            self = .object(try value.decode([String: AdvisorReportExportJSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .boolean(let decoded): try value.encode(decoded)
        case .number(let decoded): try value.encode(decoded)
        case .string(let decoded): try value.encode(decoded)
        case .array(let decoded): try value.encode(decoded)
        case .object(let decoded): try value.encode(decoded)
        }
    }
}

struct AdvisorReportHistoryExportRecord: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let id: String
    let origin: AdvisorReportOrigin
    let exactInputDigest: String
    let semanticInputDigest: String?
    let semanticInputChanged: Bool?
    let legacyReportID: String?
    let summary: AdvisorReportHistorySummary
    let presentation: AdvisorReportPresentation
    let report: AdvisorReportExportJSONValue

    init(record: AdvisorReportHistoryRecord) throws {
        let restored = try record.storedReport.restoreArchived()
        guard let presentation = record.presentation else {
            throw AdvisorReportExportError.missingPresentation
        }
        let encoded = try AdvisorReportExportJSONCoding.encoder().encode(restored)
        let report = try JSONDecoder().decode(AdvisorReportExportJSONValue.self, from: encoded)
        guard case .object = report else { throw AdvisorReportExportError.invalidHistory }
        schemaVersion = Self.currentSchemaVersion
        id = record.id
        origin = record.origin
        exactInputDigest = record.exactInputDigest
        semanticInputDigest = record.semanticInputDigest
        semanticInputChanged = record.semanticInputChanged
        legacyReportID = record.legacyReportID
        summary = record.summary
        self.presentation = presentation
        self.report = report
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, id, origin, exactInputDigest, semanticInputDigest
        case semanticInputChanged
        case legacyReportID, summary, presentation, report
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encode(id, forKey: .id)
        try values.encode(origin, forKey: .origin)
        try values.encode(exactInputDigest, forKey: .exactInputDigest)
        try values.encodeIfPresent(semanticInputDigest, forKey: .semanticInputDigest)
        if semanticInputDigest == nil { try values.encodeNil(forKey: .semanticInputDigest) }
        try values.encodeIfPresent(semanticInputChanged, forKey: .semanticInputChanged)
        if semanticInputChanged == nil { try values.encodeNil(forKey: .semanticInputChanged) }
        try values.encodeIfPresent(legacyReportID, forKey: .legacyReportID)
        if legacyReportID == nil { try values.encodeNil(forKey: .legacyReportID) }
        try values.encode(summary, forKey: .summary)
        try values.encode(presentation, forKey: .presentation)
        try values.encode(report, forKey: .report)
    }

    init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "history.export.record"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        let id = try values.decode(String.self, forKey: .id)
        let origin = try values.decode(AdvisorReportOrigin.self, forKey: .origin)
        let exact = try values.decode(String.self, forKey: .exactInputDigest)
        let semantic = try values.decodeIfPresent(String.self, forKey: .semanticInputDigest)
        let semanticChanged = try values.decodeIfPresent(
            Bool.self,
            forKey: .semanticInputChanged
        )
        let legacy = try values.decodeIfPresent(String.self, forKey: .legacyReportID)
        let summary = try values.decode(AdvisorReportHistorySummary.self, forKey: .summary)
        let presentation = try values.decode(
            AdvisorReportPresentation.self,
            forKey: .presentation
        )
        let report = try values.decode(AdvisorReportExportJSONValue.self, forKey: .report)
        guard schemaVersion == Self.currentSchemaVersion,
              summary.id == id, summary.origin == origin,
              summary.exactInputDigest == exact,
              summary.semanticInputDigest == semantic,
              summary.semanticInputChanged == semanticChanged,
              AdvisorReportValidation.isSHA256(exact),
              semantic == nil || AdvisorReportValidation.isSHA256(semantic!),
              legacy == nil || AdvisorReportValidation.isStableID(legacy!),
              case .object = report else {
            throw AdvisorReportExportError.invalidHistory
        }
        self.schemaVersion = schemaVersion
        self.id = id
        self.origin = origin
        exactInputDigest = exact
        semanticInputDigest = semantic
        semanticInputChanged = semanticChanged
        legacyReportID = legacy
        self.summary = summary
        self.presentation = presentation
        self.report = report
    }
}

struct AdvisorReportHistoryExportEnvelope: Codable, Equatable, Sendable {
    static let formatIdentifier = "Prism Advisor Report History Export"
    static let currentVersion = 1
    static let maximumReports = 5_000

    let format: String
    let formatVersion: Int
    let exportedAt: Date
    let reports: [AdvisorReportHistoryExportRecord]

    init(records: [AdvisorReportHistoryRecord], exportedAt: Date) throws {
        guard records.count <= Self.maximumReports,
              Set(records.map(\.id)).count == records.count else {
            throw AdvisorReportExportError.invalidHistory
        }
        format = Self.formatIdentifier
        formatVersion = Self.currentVersion
        self.exportedAt = try AdvisorReportExportJSONCoding.canonicalDate(exportedAt)
        reports = try records
            .sorted {
                if $0.summary.generatedAt != $1.summary.generatedAt {
                    return $0.summary.generatedAt > $1.summary.generatedAt
                }
                return $0.id < $1.id
            }
            .map(AdvisorReportHistoryExportRecord.init)
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case format, formatVersion, exportedAt, reports
    }

    init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "history.export"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let format = try values.decode(String.self, forKey: .format)
        let version = try values.decode(Int.self, forKey: .formatVersion)
        let exportedAt = try AdvisorReportExportJSONCoding.canonicalDate(
            values.decode(Date.self, forKey: .exportedAt)
        )
        let reports = try values.decode(
            [AdvisorReportHistoryExportRecord].self,
            forKey: .reports
        )
        guard format == Self.formatIdentifier, version == Self.currentVersion,
              reports.count <= Self.maximumReports,
              Set(reports.map(\.id)).count == reports.count else {
            throw AdvisorReportExportError.invalidHistory
        }
        self.format = format
        formatVersion = version
        self.exportedAt = exportedAt
        self.reports = reports
    }
}

enum AdvisorReportExportJSONCoding {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var value = encoder.singleValueContainer()
            try value.encode(timestamp(date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            guard let date = timestampFormatter().date(from: value) else {
                throw AdvisorReportExportError.invalidExportDate
            }
            return date
        }
        return decoder
    }

    static func canonicalDate(_ date: Date) throws -> Date {
        let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite, let value = Int64(exactly: milliseconds) else {
            throw AdvisorReportExportError.invalidExportDate
        }
        return Date(timeIntervalSince1970: Double(value) / 1_000)
    }

    private static func timestamp(_ date: Date) -> String {
        timestampFormatter().string(from: date)
    }

    private static func timestampFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }
}

struct AdvisorReportExportService: Sendable {
    static let maximumSingleReportBytes = 2 * 1_024 * 1_024
    static let maximumHistoryBytes = 256 * 1_024 * 1_024

    func historyJSON(
        records: [AdvisorReportHistoryRecord],
        exportedAt: Date
    ) throws -> Data {
        let data = try AdvisorReportExportJSONCoding.encoder().encode(
            AdvisorReportHistoryExportEnvelope(records: records, exportedAt: exportedAt)
        )
        guard data.count <= Self.maximumHistoryBytes else {
            throw AdvisorReportExportError.exportTooLarge(
                maximumBytes: Self.maximumHistoryBytes
            )
        }
        return data
    }

    func markdown(record: AdvisorReportHistoryRecord) throws -> Data {
        _ = try record.storedReport.restoreArchived()
        guard let presentation = record.presentation else {
            throw AdvisorReportExportError.missingPresentation
        }
        var lines = [
            "# Prism 顾问报告",
            "",
            "> 此文件未加密，可能包含 Account/Institution 名称和敏感财务信息。请只保存到可信位置。",
            "",
            "**报告来源：** \(originText(record.origin))",
            "**生成时间（北京时间）：** \(beijingTimestamp(record.summary.generatedAt))",
            "**报告历史 ID：** \(record.id)",
            "",
            "## 概览",
            "",
        ]
        appendMarkdownItem(presentation.conclusion, to: &lines)
        lines.append(contentsOf: [
            "",
            "## Account 证据覆盖",
            "",
            escapeMarkdown(presentation.accountEvidenceText),
            "",
            "## 资讯覆盖",
            "",
            escapeMarkdown(presentation.newsCoverageText),
        ])
        for section in presentation.sections {
            lines.append(contentsOf: ["", "## \(escapeMarkdown(section.title))", ""])
            if section.items.isEmpty {
                lines.append("本次分析没有可验证内容。")
            } else {
                for item in section.items {
                    appendMarkdownItem(item, to: &lines)
                    lines.append("")
                }
                if lines.last == "" { lines.removeLast() }
            }
        }
        let citations = uniqueCitations(in: presentation)
        lines.append(contentsOf: ["", "## 引用资讯", ""])
        if citations.isEmpty {
            lines.append("本报告未引用资讯。")
        } else {
            for citation in citations {
                lines.append("- [\(escapeMarkdown(citation.title))](\(markdownURL(citation.originalURL)))")
                lines.append("  - 来源：\(escapeMarkdown(citation.sourceName))")
                lines.append("  - 发布时间：\(escapeMarkdown(citation.publishedAtText))")
                lines.append("  - 署名：\(escapeMarkdown(citation.attributionText))")
            }
        }
        lines.append(contentsOf: [
            "",
            "## 审计摘要",
            "",
            "- Provider：\(escapeMarkdown(record.storedReport.audit.providerID))",
            "- 请求模型：\(escapeMarkdown(record.storedReport.audit.requestModelID))",
            "- 响应模型：\(escapeMarkdown(record.storedReport.audit.responseModelID))",
            "- Prompt 版本：\(record.storedReport.audit.promptVersion)",
            "- 校验状态：\(record.storedReport.audit.validationStatus.rawValue)",
            "- 来源账本修订：\(record.summary.sourceLedgerRevision)",
            "- 精确输入摘要：\(record.exactInputDigest)",
            "- 语义输入摘要：\(record.semanticInputDigest ?? "迁移报告未记录")",
            "- 语义输入变化：\(semanticChangeText(record.semanticInputChanged))",
            "- \(escapeMarkdown(presentation.confidenceText))",
            "- \(escapeMarkdown(presentation.modelText))",
            "",
            "仅供财务规划参考，不构成投资、法律或税务建议。",
            "",
        ])
        guard let data = lines.joined(separator: "\n").data(using: .utf8) else {
            throw AdvisorReportExportError.invalidUTF8
        }
        return try bounded(data)
    }

    func html(record: AdvisorReportHistoryRecord) throws -> Data {
        _ = try record.storedReport.restoreArchived()
        guard let presentation = record.presentation else {
            throw AdvisorReportExportError.missingPresentation
        }
        let citations = uniqueCitations(in: presentation)
        guard citations.allSatisfy({
            $0.originalURL.scheme?.lowercased() == "https"
                && $0.originalURL.host != nil
        }) else {
            throw AdvisorReportExportError.unsafeCitationURL
        }
        var body = """
        <header>
          <h1>Prism 顾问报告</h1>
          <p class="warning">此文件未加密，可能包含 Account/Institution 名称和敏感财务信息。请只保存到可信位置。</p>
          <dl>
            <dt>报告来源</dt><dd>\(htmlEscape(originText(record.origin)))</dd>
            <dt>生成时间（北京时间）</dt><dd>\(htmlEscape(beijingTimestamp(record.summary.generatedAt)))</dd>
            <dt>报告历史 ID</dt><dd><code>\(htmlEscape(record.id))</code></dd>
          </dl>
        </header>
        <main>
          <section><h2>概览</h2>\(htmlItem(presentation.conclusion))</section>
          <section><h2>Account 证据覆盖</h2><p>\(htmlEscape(presentation.accountEvidenceText))</p></section>
          <section><h2>资讯覆盖</h2><p>\(htmlEscape(presentation.newsCoverageText))</p></section>
        """
        for section in presentation.sections {
            body += "<section><h2>\(htmlEscape(section.title))</h2>"
            if section.items.isEmpty {
                body += "<p>本次分析没有可验证内容。</p>"
            } else {
                body += section.items.map(htmlItem).joined()
            }
            body += "</section>"
        }
        body += "<section><h2>引用资讯</h2>"
        if citations.isEmpty {
            body += "<p>本报告未引用资讯。</p>"
        } else {
            body += "<ul class=\"citations\">"
            for citation in citations {
                body += """
                <li><a href="\(htmlEscape(citation.originalURL.absoluteString))" rel="noreferrer noopener">\(htmlEscape(citation.title))</a>
                  <div>来源：\(htmlEscape(citation.sourceName))</div>
                  <div>发布时间：\(htmlEscape(citation.publishedAtText))</div>
                  <div>署名：\(htmlEscape(citation.attributionText))</div>
                </li>
                """
            }
            body += "</ul>"
        }
        body += """
          </section>
          <section><h2>审计摘要</h2>
            <dl>
              <dt>Provider</dt><dd>\(htmlEscape(record.storedReport.audit.providerID))</dd>
              <dt>请求模型</dt><dd>\(htmlEscape(record.storedReport.audit.requestModelID))</dd>
              <dt>响应模型</dt><dd>\(htmlEscape(record.storedReport.audit.responseModelID))</dd>
              <dt>Prompt 版本</dt><dd>\(record.storedReport.audit.promptVersion)</dd>
              <dt>校验状态</dt><dd>\(htmlEscape(record.storedReport.audit.validationStatus.rawValue))</dd>
              <dt>来源账本修订</dt><dd>\(record.summary.sourceLedgerRevision)</dd>
              <dt>置信度</dt><dd>\(htmlEscape(presentation.confidenceText))</dd>
              <dt>精确输入摘要</dt><dd><code>\(record.exactInputDigest)</code></dd>
              <dt>语义输入摘要</dt><dd><code>\(record.semanticInputDigest ?? "迁移报告未记录")</code></dd>
              <dt>语义输入变化</dt><dd>\(htmlEscape(semanticChangeText(record.semanticInputChanged)))</dd>
            </dl>
          </section>
        </main>
        <footer>仅供财务规划参考，不构成投资、法律或税务建议。</footer>
        """
        let document = """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
          <title>Prism 顾问报告</title>
          <style>
            :root { color-scheme: light dark; font-family: system-ui, sans-serif; line-height: 1.6; }
            body { max-width: 900px; margin: 0 auto; padding: 32px 24px; }
            header, section, footer { margin-bottom: 24px; }
            section { padding: 18px; border: 1px solid currentColor; border-radius: 10px; }
            h1, h2, h3 { line-height: 1.25; }
            h2 { margin-top: 0; }
            .warning { padding: 12px; border: 2px solid currentColor; font-weight: 600; }
            dl { display: grid; grid-template-columns: max-content 1fr; gap: 6px 14px; }
            dt { font-weight: 600; }
            dd { margin: 0; overflow-wrap: anywhere; }
            article + article { margin-top: 18px; padding-top: 18px; border-top: 1px solid currentColor; }
            code { overflow-wrap: anywhere; }
            a { color: inherit; text-decoration: underline; }
            .citations li + li { margin-top: 12px; }
          </style>
        </head>
        <body>\(body)</body>
        </html>
        """
        guard let data = document.data(using: .utf8) else {
            throw AdvisorReportExportError.invalidUTF8
        }
        return try bounded(data)
    }

    private func appendMarkdownItem(
        _ item: AdvisorReportItemPresentation,
        to lines: inout [String]
    ) {
        lines.append(escapeMarkdown(item.summary))
        if !item.evidence.isEmpty {
            lines.append("")
            lines.append("**本地依据**")
            lines.append(contentsOf: item.evidence.map { "- \(escapeMarkdown($0))" })
        }
        if !item.newsCitations.isEmpty {
            lines.append("")
            lines.append("**本地资讯引用**")
            for citation in item.newsCitations {
                lines.append("- [\(escapeMarkdown(citation.title))](\(markdownURL(citation.originalURL)))")
                lines.append("  - \(escapeMarkdown(citation.sourceName)) · \(escapeMarkdown(citation.publishedAtText))")
                lines.append("  - \(escapeMarkdown(citation.attributionText))")
            }
        }
    }

    private func uniqueCitations(
        in presentation: AdvisorReportPresentation
    ) -> [AdvisorNewsCitationPresentation] {
        let values = presentation.conclusion.newsCitations
            + presentation.sections.flatMap { $0.items.flatMap(\.newsCitations) }
        var seen: Set<String> = []
        return values.filter { seen.insert($0.id).inserted }
    }

    private func htmlItem(_ item: AdvisorReportItemPresentation) -> String {
        var value = "<article><h3>\(htmlEscape(item.summary))</h3>"
        if !item.evidence.isEmpty {
            value += "<h4>本地依据</h4><ul>"
            value += item.evidence.map { "<li>\(htmlEscape($0))</li>" }.joined()
            value += "</ul>"
        }
        if !item.newsCitations.isEmpty {
            value += "<h4>本地资讯引用</h4><ul>"
            for citation in item.newsCitations {
                value += """
                <li><a href="\(htmlEscape(citation.originalURL.absoluteString))" rel="noreferrer noopener">\(htmlEscape(citation.title))</a>
                  <div>\(htmlEscape(citation.sourceName)) · \(htmlEscape(citation.publishedAtText))</div>
                  <div>\(htmlEscape(citation.attributionText))</div>
                </li>
                """
            }
            value += "</ul>"
        }
        return value + "</article>"
    }

    private func originText(_ origin: AdvisorReportOrigin) -> String {
        switch origin {
        case .manual: "手动生成"
        case .automatic: "每日自动"
        }
    }

    private func semanticChangeText(_ changed: Bool?) -> String {
        switch changed {
        case true: "相较上一份报告已变化"
        case false: "相较上一份报告未变化"
        case nil: "没有可比较的上一份语义摘要"
        }
    }

    private func beijingTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func escapeMarkdown(_ value: String) -> String {
        var escaped = value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\\", with: "\\\\")
        for marker in ["`", "*", "_", "{", "}", "[", "]", "#", "|"] {
            escaped = escaped.replacingOccurrences(of: marker, with: "\\\(marker)")
        }
        return escaped
    }

    private func markdownURL(_ url: URL) -> String {
        url.absoluteString
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    private func htmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func bounded(_ data: Data) throws -> Data {
        guard data.count <= Self.maximumSingleReportBytes else {
            throw AdvisorReportExportError.exportTooLarge(
                maximumBytes: Self.maximumSingleReportBytes
            )
        }
        return data
    }
}

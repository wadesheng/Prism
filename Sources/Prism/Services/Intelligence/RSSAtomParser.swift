import Foundation

public enum FeedParsingError: Error, Equatable, Sendable {
    case invalidLimit
    case responseTooLarge(maximumBytes: Int)
    case forbiddenDTD
    case forbiddenEntity
    case malformedXML
    case documentTooComplex
    case tooManyEntries(maximum: Int)
    case missingRequiredField(String)
    case invalidURL
    case invalidDate
    case invalidText
}

public struct NewsProviderEntry: Codable, Hashable, Sendable {
    public let sourceItemID: String?
    public let title: String
    public let url: URL
    public let excerpt: String?
    public let publishedAt: Date
    public let updatedAt: Date?
    public let authors: [String]
}

public struct RSSAtomParser: Sendable {
    public static let maximumResponseBytes = 2 * 1_024 * 1_024

    public init() {}

    public func parse(_ data: Data, maximumEntries: Int) throws -> [NewsProviderEntry] {
        guard (1...NewsSourceDescriptor.maximumEntriesPerResponse).contains(maximumEntries) else {
            throw FeedParsingError.invalidLimit
        }
        guard data.count <= Self.maximumResponseBytes else {
            throw FeedParsingError.responseTooLarge(maximumBytes: Self.maximumResponseBytes)
        }
        let uppercased = XMLSecurityPreflight.decodedText(data).uppercased()
        if uppercased.contains("<!DOCTYPE") { throw FeedParsingError.forbiddenDTD }
        if uppercased.contains("<!ENTITY") { throw FeedParsingError.forbiddenEntity }

        let delegate = FeedXMLDelegate(maximumEntries: maximumEntries)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw delegate.failure ?? FeedParsingError.malformedXML }
        if let failure = delegate.failure { throw failure }
        return try delegate.entries.map(Self.makeEntry)
    }

    private static func makeEntry(_ draft: FeedEntryDraft) throws -> NewsProviderEntry {
        guard let rawTitle = draft.title,
              let title = sanitize(rawTitle, maximumBytes: NewsItem.maximumTitleBytes) else {
            throw FeedParsingError.missingRequiredField("title")
        }
        guard let rawURL = draft.url?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: rawURL),
              (try? SecureFeedURLPolicy.validateSyntacticURL(url)) != nil else {
            throw FeedParsingError.invalidURL
        }
        let publishedRaw = draft.publishedAt ?? draft.updatedAt
        guard let publishedRaw else { throw FeedParsingError.missingRequiredField("publishedAt") }
        guard let publishedAt = FeedDateParser.parse(publishedRaw) else {
            throw FeedParsingError.invalidDate
        }
        let updatedAt: Date?
        if let raw = draft.updatedAt {
            guard let parsed = FeedDateParser.parse(raw) else { throw FeedParsingError.invalidDate }
            updatedAt = parsed
        } else { updatedAt = nil }
        let excerpt: String?
        if let raw = draft.excerpt, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let cleaned = sanitize(raw, maximumBytes: NewsItem.maximumExcerptBytes) else {
                throw FeedParsingError.invalidText
            }
            excerpt = cleaned
        } else { excerpt = nil }
        let authors = draft.authors.compactMap { sanitize($0, maximumBytes: 128) }
        guard authors.count == draft.authors.count, authors.count <= NewsItem.maximumAuthors else {
            throw FeedParsingError.invalidText
        }
        return NewsProviderEntry(
            sourceItemID: draft.sourceItemID.flatMap { sanitize($0, maximumBytes: 512) },
            title: title,
            url: url,
            excerpt: excerpt,
            publishedAt: publishedAt,
            updatedAt: updatedAt,
            authors: authors
        )
    }

    private static func sanitize(_ raw: String, maximumBytes: Int) -> String? {
        var result = ""
        var insideTag = false
        for scalar in raw.unicodeScalars {
            if scalar == "<" { insideTag = true; continue }
            if scalar == ">" { insideTag = false; result.append(" "); continue }
            guard !insideTag else { continue }
            if scalar.value == 0x202A || scalar.value == 0x202B || scalar.value == 0x202D
                || scalar.value == 0x202E || scalar.value == 0x202C
                || scalar.value == 0x2066 || scalar.value == 0x2067
                || scalar.value == 0x2068 || scalar.value == 0x2069 { continue }
            if CharacterSet.controlCharacters.contains(scalar), scalar != "\n", scalar != "\t" {
                continue
            }
            result.unicodeScalars.append(scalar)
        }
        let normalized = result.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !normalized.isEmpty, normalized.utf8.count <= maximumBytes else { return nil }
        return normalized
    }
}

private enum XMLSecurityPreflight {
    static func decodedText(_ data: Data) -> String {
        if data.starts(with: [0x00, 0x00, 0xfe, 0xff]) {
            return String(data: data.dropFirst(4), encoding: .utf32BigEndian) ?? ""
        }
        if data.starts(with: [0xff, 0xfe, 0x00, 0x00]) {
            return String(data: data.dropFirst(4), encoding: .utf32LittleEndian) ?? ""
        }
        if data.starts(with: [0xfe, 0xff]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? ""
        }
        if data.starts(with: [0xff, 0xfe]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? ""
        }
        return String(decoding: data, as: UTF8.self)
    }
}

private struct FeedEntryDraft {
    var sourceItemID: String?
    var title: String?
    var url: String?
    var excerpt: String?
    var publishedAt: String?
    var updatedAt: String?
    var authors: [String] = []
}

private final class FeedXMLDelegate: NSObject, XMLParserDelegate {
    private let maximumEntries: Int
    private var depth = 0
    private var elementCount = 0
    private var current: FeedEntryDraft?
    private var currentElement = ""
    private var text = ""
    private var inAuthor = false
    private(set) var entries: [FeedEntryDraft] = []
    private(set) var failure: FeedParsingError?

    init(maximumEntries: Int) { self.maximumEntries = maximumEntries }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        depth += 1
        elementCount += 1
        guard depth <= 64, elementCount <= 25_000, attributeDict.count <= 64 else {
            failure = .documentTooComplex
            parser.abortParsing()
            return
        }
        let name = elementName.lowercased()
        if name == "item" || name == "entry" {
            guard entries.count < maximumEntries else {
                failure = .tooManyEntries(maximum: maximumEntries)
                parser.abortParsing()
                return
            }
            current = FeedEntryDraft()
        }
        if current != nil {
            currentElement = name
            text = ""
            if name == "author" { inAuthor = true }
            if name == "link", let href = attributeDict.first(where: { $0.key.lowercased() == "href" })?.value {
                let relation = attributeDict.first(where: { $0.key.lowercased() == "rel" })?.value.lowercased()
                if relation == nil || relation == "alternate" { current?.url = href }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard current != nil else { return }
        text += string
        if text.utf8.count > NewsItem.maximumExcerptBytes * 2 {
            failure = .documentTooComplex
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard current != nil else { return }
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        defer { depth -= 1 }
        let name = elementName.lowercased()
        guard current != nil else { return }
        switch name {
        case "guid", "id": current?.sourceItemID = text
        case "title": current?.title = text
        case "link" where !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            current?.url = text
        case "description", "summary", "content": current?.excerpt = text
        case "pubdate", "published": current?.publishedAt = text
        case "updated": current?.updatedAt = text
        case "name" where inAuthor: current?.authors.append(text)
        case "author":
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                current?.authors.append(text)
            }
            inAuthor = false
        case "item", "entry":
            if let current { entries.append(current) }
            current = nil
        default: break
        }
        currentElement = ""
        text = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if failure == nil { failure = .malformedXML }
    }
}

private enum FeedDateParser {
    static func parse(_ raw: String) -> Date? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: value) { return date }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss zzz"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}

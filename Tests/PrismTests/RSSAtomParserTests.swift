import Foundation
import Testing
@testable import Prism

@Suite("Bounded RSS and Atom parser")
struct RSSAtomParserTests {
    @Test("Parses Atom namespace, CDATA and pure text")
    func parsesAtom() throws {
        let xml = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Official</title>
          <entry>
            <id>n1</id>
            <title><![CDATA[Policy <b>update</b>]]></title>
            <link rel="alternate" href="https://example.gov/n1" />
            <updated>2026-07-10T08:00:00Z</updated>
            <summary>Facts &amp; context</summary>
            <author><name>Policy Office</name></author>
          </entry>
        </feed>
        """.utf8)

        let entries = try RSSAtomParser().parse(xml, maximumEntries: 10)
        #expect(entries.count == 1)
        #expect(entries[0].sourceItemID == "n1")
        #expect(entries[0].title == "Policy update")
        #expect(entries[0].excerpt == "Facts & context")
        #expect(entries[0].authors == ["Policy Office"])
        #expect(entries[0].url == URL(string: "https://example.gov/n1")!)
    }

    @Test("Parses RSS item dates, links and encoded descriptions")
    func parsesRSS() throws {
        let xml = Data("""
        <rss version="2.0"><channel><title>Official</title><item>
          <guid>release-1</guid><title>Rate decision</title>
          <link>https://example.gov/release-1</link>
          <pubDate>Fri, 10 Jul 2026 08:00:00 GMT</pubDate>
          <description>&lt;p&gt;Rates held.&lt;/p&gt;</description>
        </item></channel></rss>
        """.utf8)
        let entry = try #require(RSSAtomParser().parse(xml, maximumEntries: 10).first)
        #expect(entry.sourceItemID == "release-1")
        #expect(entry.title == "Rate decision")
        #expect(entry.excerpt == "Rates held.")
        #expect(entry.publishedAt == Date(timeIntervalSince1970: 1_783_670_400))
    }

    @Test("Rejects DTD, entity definitions and entry overflow")
    func rejectsUnsafeOrOversizedXML() throws {
        #expect(throws: FeedParsingError.forbiddenDTD) {
            try RSSAtomParser().parse(Data("<!DOCTYPE rss><rss/>".utf8), maximumEntries: 10)
        }
        #expect(throws: FeedParsingError.forbiddenEntity) {
            try RSSAtomParser().parse(Data("<!ENTITY x 'boom'><rss/>".utf8), maximumEntries: 10)
        }
        let xml = Data("<rss><channel><item><title>A</title></item><item><title>B</title></item></channel></rss>".utf8)
        #expect(throws: FeedParsingError.tooManyEntries(maximum: 1)) {
            try RSSAtomParser().parse(xml, maximumEntries: 1)
        }

        var utf16DTD = Data([0xff, 0xfe])
        utf16DTD.append(try #require(
            "<!DOCTYPE rss [<!ENTITY x 'boom'>]><rss/>".data(using: .utf16LittleEndian)
        ))
        #expect(throws: FeedParsingError.forbiddenDTD) {
            try RSSAtomParser().parse(utf16DTD, maximumEntries: 10)
        }
    }

    @Test("Rejects missing required fields and unsafe entry URLs")
    func rejectsMalformedEntries() throws {
        let missingDate = Data("<rss><channel><item><title>A</title><link>https://example.gov/a</link></item></channel></rss>".utf8)
        #expect(throws: FeedParsingError.missingRequiredField("publishedAt")) {
            try RSSAtomParser().parse(missingDate, maximumEntries: 10)
        }
        let unsafeURL = Data("<rss><channel><item><title>A</title><link>http://example.gov/a</link><pubDate>Fri, 10 Jul 2026 08:00:00 GMT</pubDate></item></channel></rss>".utf8)
        #expect(throws: FeedParsingError.invalidURL) {
            try RSSAtomParser().parse(unsafeURL, maximumEntries: 10)
        }
    }
}

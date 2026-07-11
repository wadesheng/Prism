import Foundation
import Testing
@testable import Prism

@Suite("Reviewed official intelligence source catalog")
struct OfficialNewsSourcesTests {
    @Test("Catalog uses stable unique official HTTPS descriptors")
    func catalogIntegrity() throws {
        let sources = OfficialNewsSources.all
        #expect(sources.map(\.sourceID) == [
            "official.ecb.press",
            "official.federal-reserve.press-all",
            "official.hkma.press-releases",
            "official.sec.press-releases"
        ])
        #expect(Set(sources.map(\.sourceID)).count == sources.count)
        for source in sources {
            #expect(source.sourceKind == .officialBuiltIn)
            #expect(source.feedURL.scheme == "https")
            #expect(source.termsURL.scheme == "https")
            #expect(!source.attributionText.isEmpty)
            #expect(source.minimumRefreshSeconds >= 3_600)
        }
    }

    @Test("Only sources with documented commercial display terms are enabled")
    func commercialPermissionFailsClosed() throws {
        let byID = Dictionary(uniqueKeysWithValues: OfficialNewsSources.all.map { ($0.sourceID, $0) })
        for id in [
            "official.sec.press-releases",
            "official.federal-reserve.press-all",
            "official.ecb.press"
        ] {
            let source = try #require(byID[id])
            #expect(source.permittedUse == .commercialDisplay)
            #expect(source.isEnabled)
        }

        let hkma = try #require(byID["official.hkma.press-releases"])
        #expect(hkma.permittedUse == .personalOnly)
        #expect(!hkma.isEnabled)
        #expect(hkma.licenseID == "HKMA-WEBSITE-CONSENT-REQUIRED")
    }

    @Test("Reviewed machine-readable endpoints are pinned exactly")
    func endpointReview() throws {
        let endpoints = Dictionary(uniqueKeysWithValues: OfficialNewsSources.all.map {
            ($0.sourceID, $0.feedURL.absoluteString)
        })
        #expect(endpoints["official.sec.press-releases"] == "https://www.sec.gov/news/pressreleases.rss")
        #expect(endpoints["official.federal-reserve.press-all"] == "https://www.federalreserve.gov/feeds/press_all.xml")
        #expect(endpoints["official.ecb.press"] == "https://www.ecb.europa.eu/rss/press.html")
        #expect(endpoints["official.hkma.press-releases"] == "https://www.hkma.gov.hk/eng/other-information/rss/rss_press-release.xml")
    }
}

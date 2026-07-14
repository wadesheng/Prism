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
        #expect(OfficialNewsSources.all.allSatisfy { !$0.cloudPermissions.isEligible })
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

    @Test("Only exact immutable reviewed descriptors are recognized")
    func exactReviewedDescriptor() throws {
        let reviewed = OfficialNewsSources.secPress
        #expect(OfficialNewsSources.isExactReviewedSource(reviewed))
        #expect(OfficialNewsSources.isExactReviewedSource(try copy(reviewed, isEnabled: false)))

        let mutations = [
            try copy(reviewed, sourceID: "official.sec.changed"),
            try copy(reviewed, displayName: "Changed SEC"),
            try copy(reviewed, feedURL: URL(string: "https://example.com/rebound.xml")!),
            try copy(reviewed, homepageURL: URL(string: "https://example.com")!),
            try copy(reviewed, termsURL: URL(string: "https://example.com/terms")!),
            try copy(reviewed, sourceKind: .licensedProvider),
            try copy(reviewed, languages: ["en-GB"]),
            try copy(reviewed, licenseID: "CHANGED-LICENSE"),
            try copy(reviewed, permittedUse: .personalOnly),
            try copy(reviewed, attributionText: "Changed attribution"),
            try copy(reviewed, minimumRefreshSeconds: reviewed.minimumRefreshSeconds + 1),
            try copy(reviewed, maximumEntriesPerResponse: reviewed.maximumEntriesPerResponse - 1),
            try copy(reviewed, cloudPermissions: .eligible)
        ]

        for mutation in mutations {
            #expect(!OfficialNewsSources.isExactReviewedSource(mutation))
        }
    }

    private func copy(
        _ source: NewsSourceDescriptor,
        sourceID: String? = nil,
        displayName: String? = nil,
        feedURL: URL? = nil,
        homepageURL: URL? = nil,
        termsURL: URL? = nil,
        sourceKind: NewsSourceKind? = nil,
        languages: [String]? = nil,
        licenseID: String? = nil,
        permittedUse: ExternalDataUse? = nil,
        attributionText: String? = nil,
        minimumRefreshSeconds: Int? = nil,
        maximumEntriesPerResponse: Int? = nil,
        isEnabled: Bool? = nil,
        cloudPermissions: CloudNewsPermissions? = nil
    ) throws -> NewsSourceDescriptor {
        try NewsSourceDescriptor(
            sourceID: sourceID ?? source.sourceID,
            displayName: displayName ?? source.displayName,
            feedURL: feedURL ?? source.feedURL,
            homepageURL: homepageURL ?? source.homepageURL,
            termsURL: termsURL ?? source.termsURL,
            sourceKind: sourceKind ?? source.sourceKind,
            languages: languages ?? source.languages,
            licenseID: licenseID ?? source.licenseID,
            permittedUse: permittedUse ?? source.permittedUse,
            attributionText: attributionText ?? source.attributionText,
            minimumRefreshSeconds: minimumRefreshSeconds ?? source.minimumRefreshSeconds,
            maximumEntriesPerResponse: maximumEntriesPerResponse ?? source.maximumEntriesPerResponse,
            isEnabled: isEnabled ?? source.isEnabled,
            cloudPermissions: cloudPermissions ?? source.cloudPermissions
        )
    }
}

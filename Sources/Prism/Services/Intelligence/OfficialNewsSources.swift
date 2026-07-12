import Foundation

public enum OfficialNewsSources {
    public static let all: [NewsSourceDescriptor] = [
        ecbPress,
        federalReservePress,
        hkmaPress,
        secPress
    ]

    public static let secPress = descriptor(
        sourceID: "official.sec.press-releases",
        displayName: "SEC 新闻稿",
        feedURL: "https://www.sec.gov/news/pressreleases.rss",
        homepageURL: "https://www.sec.gov/newsroom/press-releases",
        termsURL: "https://www.sec.gov/about/privacy-information",
        languages: ["en-US"],
        licenseID: "SEC-US-GOV-PUBLIC-INFORMATION",
        permittedUse: .commercialDisplay,
        attributionText: "来源：U.S. Securities and Exchange Commission（SEC）",
        isEnabled: true
    )

    public static let federalReservePress = descriptor(
        sourceID: "official.federal-reserve.press-all",
        displayName: "美联储新闻稿",
        feedURL: "https://www.federalreserve.gov/feeds/press_all.xml",
        homepageURL: "https://www.federalreserve.gov/newsevents/pressreleases.htm",
        termsURL: "https://www.federalreserve.gov/website-linking-policies.htm",
        languages: ["en-US"],
        licenseID: "FRB-US-GOV-OFFICIAL-CONTENT",
        permittedUse: .commercialDisplay,
        attributionText: "来源：Board of Governors of the Federal Reserve System",
        isEnabled: true
    )

    public static let ecbPress = descriptor(
        sourceID: "official.ecb.press",
        displayName: "欧洲央行新闻",
        feedURL: "https://www.ecb.europa.eu/rss/press.html",
        homepageURL: "https://www.ecb.europa.eu/press/html/index.en.html",
        termsURL: "https://www.ecb.europa.eu/services/using-our-site/disclaimer/html/index.en.html",
        languages: ["en"],
        licenseID: "ECB-WEBSITE-FREE-USE-WITH-ATTRIBUTION",
        permittedUse: .commercialDisplay,
        attributionText: "来源：European Central Bank；原始信息可在 ECB 网站免费获取",
        isEnabled: true
    )

    public static let hkmaPress = descriptor(
        sourceID: "official.hkma.press-releases",
        displayName: "香港金管局新闻稿",
        feedURL: "https://www.hkma.gov.hk/eng/other-information/rss/rss_press-release.xml",
        homepageURL: "https://www.hkma.gov.hk/eng/news-and-media/press-releases/",
        termsURL: "https://www.hkma.gov.hk/eng/other-information/terms-and-conditions-of-use/",
        languages: ["en-HK"],
        licenseID: "HKMA-WEBSITE-CONSENT-REQUIRED",
        permittedUse: .personalOnly,
        attributionText: "来源：Hong Kong Monetary Authority（需取得商业使用书面同意）",
        isEnabled: false
    )

    public static func isExactReviewedSource(_ candidate: NewsSourceDescriptor) -> Bool {
        all.contains { reviewed in
            reviewed.sourceID == candidate.sourceID
                && reviewed.displayName == candidate.displayName
                && reviewed.feedURL == candidate.feedURL
                && reviewed.homepageURL == candidate.homepageURL
                && reviewed.termsURL == candidate.termsURL
                && reviewed.sourceKind == candidate.sourceKind
                && reviewed.languages == candidate.languages
                && reviewed.licenseID == candidate.licenseID
                && reviewed.permittedUse == candidate.permittedUse
                && reviewed.attributionText == candidate.attributionText
                && reviewed.minimumRefreshSeconds == candidate.minimumRefreshSeconds
                && reviewed.maximumEntriesPerResponse == candidate.maximumEntriesPerResponse
        }
    }

    private static func descriptor(
        sourceID: String,
        displayName: String,
        feedURL: String,
        homepageURL: String,
        termsURL: String,
        languages: [String],
        licenseID: String,
        permittedUse: ExternalDataUse,
        attributionText: String,
        isEnabled: Bool
    ) -> NewsSourceDescriptor {
        do {
            return try NewsSourceDescriptor(
                sourceID: sourceID,
                displayName: displayName,
                feedURL: requiredURL(feedURL),
                homepageURL: requiredURL(homepageURL),
                termsURL: requiredURL(termsURL),
                sourceKind: .officialBuiltIn,
                languages: languages,
                licenseID: licenseID,
                permittedUse: permittedUse,
                attributionText: attributionText,
                minimumRefreshSeconds: 21_600,
                maximumEntriesPerResponse: 500,
                isEnabled: isEnabled
            )
        } catch {
            preconditionFailure("Invalid reviewed official source descriptor: \(sourceID)")
        }
    }

    private static func requiredURL(_ value: String) -> URL {
        guard let url = URL(string: value) else {
            preconditionFailure("Invalid reviewed official source URL")
        }
        return url
    }
}

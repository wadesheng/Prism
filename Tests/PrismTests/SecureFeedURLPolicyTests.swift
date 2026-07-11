import Foundation
import Testing
@testable import Prism

@Suite("Secure feed URL policy")
struct SecureFeedURLPolicyTests {
    @Test("Allows ordinary public HTTPS feed syntax")
    func allowsPublicHTTPS() throws {
        let url = URL(string: "https://www.sec.gov/news/pressreleases.rss")!
        #expect(try SecureFeedURLPolicy.validateSyntacticURL(url) == url)
    }

    @Test(arguments: [
        "http://example.com/feed",
        "https://user:password@example.com/feed",
        "https://example.com:8443/feed",
        "https://localhost/feed",
        "https://service.local/feed",
        "https://127.0.0.1/feed",
        "https://[::1]/feed",
        "https://169.254.169.254/feed"
    ])
    func rejectsUnsafeSyntax(rawURL: String) throws {
        #expect(throws: (any Error).self) {
            try SecureFeedURLPolicy.validateSyntacticURL(#require(URL(string: rawURL)))
        }
    }

    @Test("Rejects DNS answers that include private or reserved addresses")
    func rejectsUnsafeResolution() throws {
        #expect(throws: SecureFeedURLPolicyError.forbiddenResolvedAddress) {
            try SecureFeedURLPolicy.validateResolvedAddresses(["93.184.216.34", "10.0.0.2"])
        }
        try SecureFeedURLPolicy.validateResolvedAddresses(["93.184.216.34", "2606:2800:220:1:248:1893:25c8:1946"])
    }

    @Test(arguments: [
        "0.0.0.0", "10.0.0.1", "100.64.0.1", "127.0.0.1",
        "169.254.1.1", "172.16.0.1", "192.0.0.1", "192.0.2.1",
        "192.168.0.1", "198.18.0.1", "198.51.100.1", "203.0.113.1",
        "224.0.0.1", "255.255.255.255", "::1", "fe80::1", "fc00::1",
        "2001:db8::1", "ff02::1"
    ])
    func rejectsEveryNonGlobalAddress(address: String) throws {
        #expect(throws: SecureFeedURLPolicyError.forbiddenResolvedAddress) {
            try SecureFeedURLPolicy.validateResolvedAddresses([address])
        }
    }

    @Test("Foundation exposes an IPv6 URL host with brackets on this platform")
    func documentsIPv6HostRepresentation() throws {
        let url = try #require(URL(string: "https://[::1]/feed"))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "[::1]")
    }
}

import Darwin
import Foundation

public enum SecureFeedURLPolicyError: Error, Equatable, Sendable {
    case invalidScheme
    case credentialsNotAllowed
    case nonDefaultPort
    case missingHost
    case forbiddenHost
    case invalidAddress
    case forbiddenResolvedAddress
    case noResolvedAddress
}

public enum SecureFeedURLPolicy {
    public static func validateSyntacticURL(_ url: URL) throws -> URL {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https" else {
            throw SecureFeedURLPolicyError.invalidScheme
        }
        guard components.user == nil, components.password == nil else {
            throw SecureFeedURLPolicyError.credentialsNotAllowed
        }
        guard components.port == nil || components.port == 443 else {
            throw SecureFeedURLPolicyError.nonDefaultPort
        }
        guard let host = components.host?.lowercased(), !host.isEmpty else {
            throw SecureFeedURLPolicyError.missingHost
        }
        guard host != "localhost", !host.hasSuffix(".localhost"),
              !host.hasSuffix(".local"), !isIPAddress(host) else {
            throw SecureFeedURLPolicyError.forbiddenHost
        }
        return url
    }

    public static func validateResolvedAddresses(_ addresses: [String]) throws {
        guard !addresses.isEmpty else { throw SecureFeedURLPolicyError.noResolvedAddress }
        for address in addresses {
            guard let classification = classify(address) else {
                throw SecureFeedURLPolicyError.invalidAddress
            }
            guard classification == .publiclyRoutable else {
                throw SecureFeedURLPolicyError.forbiddenResolvedAddress
            }
        }
    }

    private enum AddressClassification { case publiclyRoutable, forbidden }

    private static func isIPAddress(_ host: String) -> Bool { classify(host) != nil }

    private static func classify(_ raw: String) -> AddressClassification? {
        let address: String
        if raw.hasPrefix("["), raw.hasSuffix("]") {
            address = String(raw.dropFirst().dropLast())
        } else {
            address = raw
        }
        var ipv4 = in_addr()
        if address.withCString({ inet_pton(AF_INET, $0, &ipv4) }) == 1 {
            let value = UInt32(bigEndian: ipv4.s_addr)
            let a = UInt8((value >> 24) & 0xff)
            let b = UInt8((value >> 16) & 0xff)
            let forbidden = a == 0 || a == 10 || a == 127 || a >= 224
                || (a == 100 && (64...127).contains(b))
                || (a == 169 && b == 254)
                || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 0)
                || (a == 192 && b == 168)
                || (a == 198 && (b == 18 || b == 19))
                || (a == 198 && b == 51 && UInt8((value >> 8) & 0xff) == 100)
                || (a == 203 && b == 0 && UInt8((value >> 8) & 0xff) == 113)
            return forbidden ? .forbidden : .publiclyRoutable
        }

        var ipv6 = in6_addr()
        if address.withCString({ inet_pton(AF_INET6, $0, &ipv6) }) == 1 {
            let first = withUnsafeBytes(of: &ipv6) { Array($0) }
            guard first.count == 16 else { return .forbidden }
            let isDocumentationPrefix = first[0] == 0x20 && first[1] == 0x01
                && first[2] == 0x0d && first[3] == 0xb8
            let isGlobalUnicast = (first[0] & 0xe0) == 0x20 && !isDocumentationPrefix
            return isGlobalUnicast ? .publiclyRoutable : .forbidden
        }
        return nil
    }
}

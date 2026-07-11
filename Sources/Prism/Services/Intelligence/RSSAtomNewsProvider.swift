import Darwin
import Foundation

public protocol FeedHostResolving: Sendable {
    func resolve(host: String) async throws -> [String]
}

public struct SystemFeedHostResolver: FeedHostResolving {
    public init() {}

    public func resolve(host: String) async throws -> [String] {
        var hints = addrinfo(
            ai_flags: AI_ADDRCONFIG,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var result: UnsafeMutablePointer<addrinfo>?
        let code = getaddrinfo(host, nil, &hints, &result)
        guard code == 0, let first = result else { throw NewsProviderError.transportUnavailable }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let current = cursor {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(
                current.pointee.ai_addr,
                current.pointee.ai_addrlen,
                &buffer,
                socklen_t(buffer.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 {
                addresses.append(String(
                    decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                    as: UTF8.self
                ))
            }
            cursor = current.pointee.ai_next
        }
        return Array(Set(addresses)).sorted()
    }
}

public struct RSSAtomNewsProvider: NewsProvider {
    private let httpClient: any HTTPClient
    private let hostResolver: any FeedHostResolving
    private let userAgent: String
    private let parser: RSSAtomParser

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        hostResolver: any FeedHostResolving = SystemFeedHostResolver(),
        userAgent: String,
        parser: RSSAtomParser = RSSAtomParser()
    ) {
        self.httpClient = httpClient
        self.hostResolver = hostResolver
        self.userAgent = userAgent
        self.parser = parser
    }

    public func fetch(_ request: NewsProviderRequest) async throws -> NewsProviderResponse {
        guard request.source.isEnabled else { throw NewsProviderError.serviceUnavailable }
        let isPermitted = request.source.permittedUse == .commercialDisplay
            || (request.source.sourceKind == .userSupplied
                && request.source.permittedUse == .personalOnly)
        guard isPermitted else {
            throw NewsProviderError.licenseNotPermitted
        }
        let url: URL
        do {
            url = try SecureFeedURLPolicy.validateSyntacticURL(request.source.feedURL)
            guard let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host else {
                throw SecureFeedURLPolicyError.missingHost
            }
            let addresses = try await hostResolver.resolve(host: host)
            try SecureFeedURLPolicy.validateResolvedAddresses(addresses)
        } catch is CancellationError {
            throw NewsProviderError.cancelled
        } catch {
            throw NewsProviderError.transportUnavailable
        }
        try Task.checkCancellation()

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue("application/atom+xml, application/rss+xml, application/xml, text/xml;q=0.9", forHTTPHeaderField: "Accept")
        urlRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let eTag = request.conditionalState?.eTag {
            urlRequest.setValue(eTag, forHTTPHeaderField: "If-None-Match")
        }
        if let modified = request.conditionalState?.lastModified {
            urlRequest.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
        }

        let response: HTTPResponse
        do {
            response = try await httpClient.send(
                urlRequest,
                timeout: 15,
                maximumResponseBytes: RSSAtomParser.maximumResponseBytes
            )
        } catch let error as HTTPClientError {
            switch error {
            case .timeout: throw NewsProviderError.timeout
            case .cancelled: throw NewsProviderError.cancelled
            case .transportUnavailable: throw NewsProviderError.transportUnavailable
            case .responseTooLarge: throw NewsProviderError.responseTooLarge
            case .invalidResponse: throw NewsProviderError.redirectNotPermitted
            }
        } catch is CancellationError {
            throw NewsProviderError.cancelled
        } catch {
            throw NewsProviderError.transportUnavailable
        }

        if response.statusCode == 304 {
            return NewsProviderResponse(
                status: .notModified,
                entries: [],
                conditionalState: request.conditionalState,
                retrievedAt: request.requestedAt
            )
        }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw NewsProviderError.unauthorized
        }
        if response.statusCode == 429 {
            throw NewsProviderError.rateLimited(
                retryAfter: Self.retryAfter(response.header(named: "Retry-After"), relativeTo: request.requestedAt)
            )
        }
        if (500...599).contains(response.statusCode) { throw NewsProviderError.serviceUnavailable }
        guard response.statusCode == 200 else { throw NewsProviderError.malformedResponse }

        if let finalURL = response.finalURL {
            guard Self.sameOrigin(url, finalURL) else {
                throw NewsProviderError.redirectNotPermitted
            }
            do {
                _ = try SecureFeedURLPolicy.validateSyntacticURL(finalURL)
                guard let finalHost = URLComponents(
                    url: finalURL, resolvingAgainstBaseURL: false
                )?.host else { throw SecureFeedURLPolicyError.missingHost }
                try SecureFeedURLPolicy.validateResolvedAddresses(
                    try await hostResolver.resolve(host: finalHost)
                )
            } catch is CancellationError {
                throw NewsProviderError.cancelled
            } catch let error as NewsProviderError {
                throw error
            } catch {
                throw NewsProviderError.transportUnavailable
            }
        }
        if let contentType = response.header(named: "Content-Type")?.lowercased(),
           !contentType.contains("xml"),
           !contentType.contains("rss"),
           !contentType.contains("atom") {
            throw NewsProviderError.unsupportedFormat
        }

        let entries: [NewsProviderEntry]
        do {
            entries = try parser.parse(response.body, maximumEntries: request.maximumEntries)
                .filter { $0.publishedAt >= request.cutoff }
        } catch FeedParsingError.responseTooLarge {
            throw NewsProviderError.responseTooLarge
        } catch {
            throw NewsProviderError.malformedResponse
        }
        let eTag = response.header(named: "ETag")
        let lastModified = response.header(named: "Last-Modified")
        let conditional: NewsConditionalState?
        if eTag != nil || lastModified != nil {
            conditional = try NewsConditionalState(eTag: eTag, lastModified: lastModified)
        } else {
            conditional = request.conditionalState
        }
        return NewsProviderResponse(
            status: .modified,
            entries: entries,
            conditionalState: conditional,
            retrievedAt: request.requestedAt
        )
    }

    private static func retryAfter(_ raw: String?, relativeTo now: Date) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if let seconds = TimeInterval(raw), seconds >= 0 { return now.addingTimeInterval(seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: raw)
    }

    private static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = URLComponents(url: lhs, resolvingAgainstBaseURL: false),
              let right = URLComponents(url: rhs, resolvingAgainstBaseURL: false) else {
            return false
        }
        return left.scheme?.lowercased() == right.scheme?.lowercased()
            && left.host?.lowercased() == right.host?.lowercased()
            && (left.port ?? 443) == (right.port ?? 443)
    }
}

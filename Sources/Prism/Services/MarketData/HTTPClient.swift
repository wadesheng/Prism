import Foundation

public enum HTTPClientError: Error, Equatable, Sendable {
    case invalidResponse
    case responseTooLarge(maximumBytes: Int)
    case timeout
    case cancelled
    case transportUnavailable
}

public enum HTTPRedirectPolicy: Sendable {
    case sameOriginOnce
    case rejectAll
}

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data
    public let finalURL: URL?

    public init(
        statusCode: Int,
        headers: [String: String],
        body: Data,
        finalURL: URL? = nil
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.finalURL = finalURL
    }

    public func header(named name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

public protocol HTTPClient: Sendable {
    func send(
        _ request: URLRequest,
        timeout: TimeInterval,
        maximumResponseBytes: Int
    ) async throws -> HTTPResponse
}

public struct URLSessionHTTPClient: HTTPClient, @unchecked Sendable {
    private let configuration: URLSessionConfiguration
    private let redirectPolicy: HTTPRedirectPolicy

    public init(
        configuration: URLSessionConfiguration = .ephemeral,
        redirectPolicy: HTTPRedirectPolicy = .sameOriginOnce
    ) {
        self.configuration = configuration.copy() as? URLSessionConfiguration ?? configuration
        self.redirectPolicy = redirectPolicy
    }

    public func send(
        _ request: URLRequest,
        timeout: TimeInterval,
        maximumResponseBytes: Int
    ) async throws -> HTTPResponse {
        guard timeout > 0, timeout.isFinite, maximumResponseBytes > 0 else {
            throw HTTPClientError.invalidResponse
        }
        var request = request
        request.timeoutInterval = timeout
        let redirectCompletionGate = HTTPRedirectCompletionGate()
        let redirectDelegate = HTTPRedirectDelegate(
            origin: request.url,
            redirectPolicy: redirectPolicy,
            completionGate: redirectCompletionGate
        )
        let session = URLSession(
            configuration: configuration,
            delegate: redirectDelegate,
            delegateQueue: nil
        )
        defer { session.invalidateAndCancel() }

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let response = response as? HTTPURLResponse else {
                throw HTTPClientError.invalidResponse
            }
            if response.expectedContentLength > Int64(maximumResponseBytes) {
                throw HTTPClientError.responseTooLarge(maximumBytes: maximumResponseBytes)
            }
            var body = Data()
            body.reserveCapacity(
                min(max(Int(response.expectedContentLength), 0), maximumResponseBytes)
            )
            for try await byte in bytes {
                guard body.count < maximumResponseBytes else {
                    throw HTTPClientError.responseTooLarge(maximumBytes: maximumResponseBytes)
                }
                body.append(byte)
            }
            let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, entry in
                guard let key = entry.key as? String else { return }
                result[key] = String(describing: entry.value)
            }
            try redirectCompletionGate.validateSuccessfulCompletion()
            return HTTPResponse(
                statusCode: response.statusCode,
                headers: headers,
                body: body,
                finalURL: response.url
            )
        } catch let error as HTTPClientError {
            if redirectCompletionGate.blockedRedirect { throw HTTPClientError.invalidResponse }
            throw error
        } catch let error as URLError {
            if redirectCompletionGate.blockedRedirect { throw HTTPClientError.invalidResponse }
            switch error.code {
            case .cancelled: throw HTTPClientError.cancelled
            case .timedOut: throw HTTPClientError.timeout
            case .notConnectedToInternet,
                 .networkConnectionLost,
                 .cannotConnectToHost,
                 .cannotFindHost,
                 .dnsLookupFailed:
                throw HTTPClientError.transportUnavailable
            default:
                throw HTTPClientError.invalidResponse
            }
        } catch is CancellationError {
            if redirectCompletionGate.blockedRedirect { throw HTTPClientError.invalidResponse }
            throw HTTPClientError.cancelled
        } catch {
            if redirectCompletionGate.blockedRedirect { throw HTTPClientError.invalidResponse }
            throw HTTPClientError.invalidResponse
        }
    }
}

final class HTTPRedirectCompletionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var didBlockRedirect = false

    var blockedRedirect: Bool { lock.withLock { didBlockRedirect } }

    func recordBlockedRedirect() {
        lock.withLock { didBlockRedirect = true }
    }

    func validateSuccessfulCompletion() throws {
        guard !blockedRedirect else { throw HTTPClientError.invalidResponse }
    }
}

struct SameOriginHTTPRedirectPolicy: Sendable {
    private let scheme: String?
    private let host: String?
    private let port: Int?
    private var didFollowRedirect = false

    init(origin: URL?) {
        scheme = origin?.scheme?.lowercased()
        host = origin?.host?.lowercased()
        port = Self.effectivePort(origin)
    }

    mutating func shouldFollow(_ destination: URL?) -> Bool {
        guard !didFollowRedirect,
              destination?.scheme?.lowercased() == scheme,
              destination?.host?.lowercased() == host,
              Self.effectivePort(destination) == port else { return false }
        didFollowRedirect = true
        return true
    }

    private static func effectivePort(_ url: URL?) -> Int? {
        if let port = url?.port { return port }
        switch url?.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }
}

private final class HTTPRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let redirectPolicy: HTTPRedirectPolicy
    private let completionGate: HTTPRedirectCompletionGate
    private var sameOriginPolicy: SameOriginHTTPRedirectPolicy

    init(
        origin: URL?,
        redirectPolicy: HTTPRedirectPolicy,
        completionGate: HTTPRedirectCompletionGate
    ) {
        self.redirectPolicy = redirectPolicy
        self.completionGate = completionGate
        sameOriginPolicy = SameOriginHTTPRedirectPolicy(origin: origin)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let shouldFollow = lock.withLock {
            let allowed = switch redirectPolicy {
            case .sameOriginOnce:
                sameOriginPolicy.shouldFollow(request.url)
            case .rejectAll:
                false
            }
            return allowed
        }
        guard shouldFollow else {
            completionGate.recordBlockedRedirect()
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }
}

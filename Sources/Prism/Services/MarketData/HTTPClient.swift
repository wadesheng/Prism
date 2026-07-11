import Foundation

public enum HTTPClientError: Error, Equatable, Sendable {
    case invalidResponse
    case responseTooLarge(maximumBytes: Int)
    case timeout
    case cancelled
    case transportUnavailable
}

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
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

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        self.configuration = configuration.copy() as? URLSessionConfiguration ?? configuration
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
        let redirectDelegate = SameOriginRedirectDelegate(origin: request.url)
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
            return HTTPResponse(
                statusCode: response.statusCode,
                headers: headers,
                body: body
            )
        } catch let error as HTTPClientError {
            if redirectDelegate.blockedRedirect { throw HTTPClientError.invalidResponse }
            throw error
        } catch let error as URLError {
            if redirectDelegate.blockedRedirect { throw HTTPClientError.invalidResponse }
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
            if redirectDelegate.blockedRedirect { throw HTTPClientError.invalidResponse }
            throw HTTPClientError.cancelled
        } catch {
            if redirectDelegate.blockedRedirect { throw HTTPClientError.invalidResponse }
            throw HTTPClientError.invalidResponse
        }
    }
}

private final class SameOriginRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let scheme: String?
    private let host: String?
    private let port: Int?
    private let lock = NSLock()
    private var didBlockRedirect = false

    var blockedRedirect: Bool { lock.withLock { didBlockRedirect } }

    init(origin: URL?) {
        scheme = origin?.scheme?.lowercased()
        host = origin?.host?.lowercased()
        port = origin?.port
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard request.url?.scheme?.lowercased() == scheme,
              request.url?.host?.lowercased() == host,
              request.url?.port == port else {
            lock.withLock { didBlockRedirect = true }
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }
}

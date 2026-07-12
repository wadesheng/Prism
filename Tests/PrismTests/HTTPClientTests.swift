import Foundation
import Testing
@testable import Prism

@Suite("HTTP client redirect policy", .serialized)
struct HTTPClientTests {
    @Test("Default policy follows one same-origin redirect")
    func defaultSameOriginOnce() async throws {
        RedirectPolicyURLProtocol.install { request in
            if request.url?.path == "/start" {
                return .redirect(status: 302, destination: URL(string: "https://api.example.com/next")!)
            }
            return .data(Data("ok".utf8), status: 200)
        }

        let response = try await makeClient().send(
            authorizedRequest("https://api.example.com/start"),
            timeout: 1,
            maximumResponseBytes: 1_024
        )

        #expect(response.statusCode == 200)
        #expect(response.body == Data("ok".utf8))
        #expect(RedirectPolicyURLProtocol.requestURLs.count == 2)
    }

    @Test("Reject-all blocks every redirect status before a follow-up request", arguments: [301, 302, 303, 307, 308])
    func rejectAllStatuses(status: Int) async {
        RedirectPolicyURLProtocol.install { _ in
            .redirect(status: status, destination: URL(string: "https://api.example.com/next")!)
        }

        await #expect(throws: HTTPClientError.invalidResponse) {
            try await makeClient(redirectPolicy: .rejectAll).send(
                authorizedRequest("https://api.example.com/start"),
                timeout: 1,
                maximumResponseBytes: 1_024
            )
        }
        #expect(RedirectPolicyURLProtocol.requestURLs.count == 1)
        #expect(RedirectPolicyURLProtocol.authorizationHeaders == ["Bearer never-forward"])
    }

    @Test("Reject-all blocks same-origin, cross-origin, and relative redirects", arguments: [
        "https://api.example.com/next",
        "https://attacker.invalid/collect",
        "/relative-next"
    ])
    func rejectAllDestinations(location: String) async throws {
        RedirectPolicyURLProtocol.install { request in
            let destination = try #require(URL(string: location, relativeTo: request.url)?.absoluteURL)
            return .redirect(status: 302, destination: destination)
        }

        await #expect(throws: HTTPClientError.invalidResponse) {
            try await makeClient(redirectPolicy: .rejectAll).send(
                authorizedRequest("https://api.example.com/start"),
                timeout: 1,
                maximumResponseBytes: 1_024
            )
        }
        #expect(RedirectPolicyURLProtocol.requestURLs.count == 1)
        #expect(!RedirectPolicyURLProtocol.requestURLs.contains {
            $0.host == "attacker.invalid"
        })
    }

    @Test("Default policy still rejects a cross-origin redirect without leaking authorization")
    func defaultCrossOriginRejection() async {
        RedirectPolicyURLProtocol.install { _ in
            .redirect(status: 302, destination: URL(string: "https://attacker.invalid/collect")!)
        }

        await #expect(throws: HTTPClientError.invalidResponse) {
            try await makeClient().send(
                authorizedRequest("https://api.example.com/start"),
                timeout: 1,
                maximumResponseBytes: 1_024
            )
        }
        #expect(RedirectPolicyURLProtocol.requestURLs.count == 1)
        #expect(RedirectPolicyURLProtocol.authorizationHeaders == ["Bearer never-forward"])
    }

    @Test("Default policy blocks a redirect loop after one same-origin hop")
    func defaultRedirectLoop() async {
        RedirectPolicyURLProtocol.install { request in
            let destinationPath = request.url?.path == "/one" ? "/two" : "/one"
            return .redirect(
                status: 302,
                destination: URL(string: "https://api.example.com\(destinationPath)")!
            )
        }

        await #expect(throws: HTTPClientError.invalidResponse) {
            try await makeClient().send(
                authorizedRequest("https://api.example.com/one"),
                timeout: 1,
                maximumResponseBytes: 1_024
            )
        }
        #expect(RedirectPolicyURLProtocol.requestURLs.count == 2)
    }

    @Test("A blocked redirect fails closed even when the original response completes successfully")
    func blockedRedirectSuccessfulCompletionRace() {
        let gate = HTTPRedirectCompletionGate()

        gate.recordBlockedRedirect()

        #expect(throws: HTTPClientError.invalidResponse) {
            try gate.validateSuccessfulCompletion()
        }
    }

    private func makeClient(
        redirectPolicy: HTTPRedirectPolicy = .sameOriginOnce
    ) -> URLSessionHTTPClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectPolicyURLProtocol.self]
        return URLSessionHTTPClient(
            configuration: configuration,
            redirectPolicy: redirectPolicy
        )
    }

    private func authorizedRequest(_ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue("Bearer never-forward", forHTTPHeaderField: "Authorization")
        return request
    }
}

private final class RedirectPolicyURLProtocol: URLProtocol, @unchecked Sendable {
    enum Stub: Sendable {
        case data(Data, status: Int)
        case redirect(status: Int, destination: URL)
    }

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var handler: (@Sendable (URLRequest) throws -> Stub)?
        var requests: [URLRequest] = []
    }

    private static let state = State()

    static var requestURLs: [URL] {
        state.lock.withLock { state.requests.compactMap(\.url) }
    }

    static var authorizationHeaders: [String] {
        state.lock.withLock {
            state.requests.compactMap { $0.value(forHTTPHeaderField: "Authorization") }
        }
    }

    static func install(_ handler: @escaping @Sendable (URLRequest) throws -> Stub) {
        state.lock.withLock {
            state.handler = handler
            state.requests = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = Self.state.lock.withLock { () -> (@Sendable (URLRequest) throws -> Stub)? in
            Self.state.requests.append(request)
            return Self.state.handler
        }
        do {
            switch try handler?(request) ?? .data(Data(), status: 500) {
            case .data(let data, let status):
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: [:]
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            case .redirect(let status, let destination):
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": destination.absoluteString]
                )!
                var redirectedRequest = request
                redirectedRequest.url = destination
                client?.urlProtocol(
                    self,
                    wasRedirectedTo: redirectedRequest,
                    redirectResponse: response
                )
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

import Foundation

enum OpenAIAdvisorBaseURLError: Error, Equatable, Sendable {
    case invalid
}

struct OpenAIAdvisorEndpoints: Equatable, Sendable {
    let baseURL: URL
    let responses: URL
    let models: URL
    let model: URL
}

final class OpenAIAdvisorEndpointState: @unchecked Sendable {
    private let lock = NSLock()
    private var customBaseURL: URL?

    init(customBaseURL: URL? = nil) {
        self.customBaseURL = customBaseURL
    }

    func endpoints() -> OpenAIAdvisorEndpoints {
        lock.withLock {
            OpenAIAdvisorConfiguration.endpoints(customBaseURL: customBaseURL)
        }
    }

    func setCustomBaseURL(_ value: URL?) {
        lock.withLock {
            customBaseURL = value
        }
    }
}

enum OpenAIAdvisorConfiguration {
    static let providerID = "openai.responses"
    static let requestModelID = "gpt-5.6-sol"
    static let defaultBaseURL = URL(string: "https://api.openai.com/v1")!
    static let endpoint = endpoints(customBaseURL: nil).responses
    static let modelEndpoint = endpoints(customBaseURL: nil).model

    static func endpoints(customBaseURL: URL?) -> OpenAIAdvisorEndpoints {
        let baseURL = customBaseURL ?? defaultBaseURL
        return OpenAIAdvisorEndpoints(
            baseURL: baseURL,
            responses: baseURL.appending(path: "responses"),
            models: baseURL.appending(path: "models"),
            model: baseURL
                .appending(path: "models")
                .appending(path: requestModelID)
        )
    }

    static func normalizedCustomBaseURL(from rawValue: String) throws -> URL? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let allowedSchemes = ["https", "http"]
        guard value.utf8.count <= 2_048,
              value.rangeOfCharacter(from: .controlCharacters) == nil,
              var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              allowedSchemes.contains(scheme),
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw OpenAIAdvisorBaseURLError.invalid
        }

        components.scheme = scheme
        components.host = host.lowercased()
        var path = components.percentEncodedPath
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.percentEncodedPath = path
        let pathSegments = (path.removingPercentEncoding ?? path)
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { $0.lowercased() }
        let modelPathSuffix = [
            "models",
            requestModelID.lowercased(),
        ]
        guard pathSegments.last != "responses",
              pathSegments.last != "models",
              !pathSegments.suffix(modelPathSuffix.count)
                .elementsEqual(modelPathSuffix) else {
            throw OpenAIAdvisorBaseURLError.invalid
        }
        guard let normalized = components.url,
              normalized.absoluteString.utf8.count <= 2_048 else {
            throw OpenAIAdvisorBaseURLError.invalid
        }
        return normalized == defaultBaseURL ? nil : normalized
    }
}

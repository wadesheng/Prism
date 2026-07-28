import Foundation

struct DeepSeekChatAdvisorProvider: AdvisorCandidateProviding, Sendable {
    let providerID = DeepSeekAdvisorConfiguration.providerID

    private let credentials: any AdvisorCredentialManaging
    private let httpClient: any HTTPClient
    private let requestFactory: DeepSeekAdvisorRequestFactory

    init(
        credentials: any AdvisorCredentialManaging,
        httpClient: any HTTPClient = URLSessionHTTPClient(redirectPolicy: .rejectAll),
        requestFactory: DeepSeekAdvisorRequestFactory = DeepSeekAdvisorRequestFactory()
    ) {
        self.credentials = credentials
        self.httpClient = httpClient
        self.requestFactory = requestFactory
    }

    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult {
        try Self.requireActiveTask()
        let key: String
        do { key = try await AdvisorCredentialBackgroundAccess.apiKey(in: credentials) }
        catch { throw mapCredential(error) }
        try Self.requireActiveTask()
        let initialRequest = try requestFactory.make(input: input, apiKey: key)
        let resolved: (candidate: AdvisorReportCandidate, model: String)
        let generationSource: AdvisorGenerationSource
        do {
            resolved = try await candidate(from: initialRequest, input: input)
            generationSource = .providerResponse
        } catch AdvisorProviderError.invalidCandidate {
            try Self.requireActiveTask()
            resolved = (
                try requestFactory.locallyValidatedFallback(for: input),
                DeepSeekAdvisorConfiguration.requestModelID
            )
            generationSource = .localValidatedFallback
        }
        return AdvisorCandidateResult(
            candidate: resolved.candidate,
            providerID: providerID,
            requestModelID: DeepSeekAdvisorConfiguration.requestModelID,
            responseModelID: resolved.model,
            promptVersion: DeepSeekAdvisorRequestFactory.promptVersion,
            generationSource: generationSource
        )
    }

    private func candidate(
        from request: URLRequest,
        input: AdvisorAnalysisInput
    ) async throws -> (candidate: AdvisorReportCandidate, model: String) {
        let response: HTTPResponse
        do {
            response = try await httpClient.send(
                request,
                timeout: 90,
                maximumResponseBytes: 131_072
            )
        } catch {
            throw mapHTTP(error)
        }
        try Self.requireActiveTask()
        try Self.requireSuccess(response.statusCode)
        try Self.requireJSONContentType(response)
        let extracted: (model: String, content: String)
        do {
            extracted = try Self.extractCandidate(from: response.body)
        } catch {
            throw error
        }
        guard extracted.model == DeepSeekAdvisorConfiguration.requestModelID else {
            throw AdvisorProviderError.malformedEnvelope
        }
        let candidateData = Data(extracted.content.utf8)
        do {
            try StrictJSONPreflight.validate(candidateData, maximumBytes: 131_072)
        } catch {
            throw AdvisorProviderError.invalidCandidate
        }
        let candidate: AdvisorReportCandidate
        do {
            candidate = try JSONDecoder().decode(AdvisorReportCandidate.self, from: candidateData)
        } catch {
            throw AdvisorProviderError.invalidCandidate
        }
        do {
            _ = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        } catch {
            throw AdvisorProviderError.invalidCandidate
        }
        return (candidate, extracted.model)
    }

    func testConnection() async throws {
        try Self.requireActiveTask()
        let key: String
        do { key = try await AdvisorCredentialBackgroundAccess.apiKey(in: credentials) }
        catch { throw mapCredential(error) }
        var request = URLRequest(url: DeepSeekAdvisorConfiguration.modelsEndpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let response: HTTPResponse
        do {
            response = try await httpClient.send(
                request,
                timeout: 30,
                maximumResponseBytes: 32_768
            )
        } catch {
            throw mapHTTP(error)
        }
        try Self.requireActiveTask()
        try Self.requireSuccess(response.statusCode)
        try Self.requireJSONContentType(response)
        do {
            try StrictJSONPreflight.validate(response.body, maximumBytes: 32_768)
            let root = try Self.object(response.body)
            guard Set(root.keys) == ["object", "data"],
                  root["object"] as? String == "list",
                  let rawModels = root["data"] as? [Any] else {
                throw AdvisorProviderError.malformedEnvelope
            }
            let models = try rawModels.map { raw -> String in
                guard let value = raw as? [String: Any],
                      Set(value.keys) == ["id", "object", "owned_by"],
                      value["object"] as? String == "model",
                      let id = value["id"] as? String,
                      value["owned_by"] is String else {
                    throw AdvisorProviderError.malformedEnvelope
                }
                return id
            }
            guard models.contains(DeepSeekAdvisorConfiguration.requestModelID) else {
                throw AdvisorProviderError.permissionDenied
            }
        } catch let error as AdvisorProviderError {
            throw error
        } catch {
            throw AdvisorProviderError.malformedEnvelope
        }
    }

    private static func extractCandidate(from data: Data) throws -> (model: String, content: String) {
        do { try StrictJSONPreflight.validate(data, maximumBytes: 131_072) }
        catch StrictJSONPreflightError.tooLarge { throw AdvisorProviderError.responseTooLarge }
        catch { throw AdvisorProviderError.malformedEnvelope }
        let root = try object(data)
        guard Set(root.keys).isSubset(of: [
            "id", "object", "created", "model", "choices", "usage", "system_fingerprint"
        ]), root["object"] as? String == "chat.completion",
              let model = root["model"] as? String,
              let choices = root["choices"] as? [Any], choices.count == 1,
              let choice = choices.first as? [String: Any],
              Set(choice.keys).isSubset(of: ["index", "message", "logprobs", "finish_reason"]),
              choice["index"] as? Int == 0,
              let finishReason = choice["finish_reason"] as? String else {
            throw AdvisorProviderError.malformedEnvelope
        }
        guard finishReason == "stop" else {
            if finishReason == "length" { throw AdvisorProviderError.incompleteResponse }
            throw AdvisorProviderError.malformedEnvelope
        }
        guard let message = choice["message"] as? [String: Any],
              Set(message.keys).isSubset(of: [
                "role", "content", "reasoning_content", "tool_calls", "function_call", "refusal"
              ]),
              message["role"] as? String == "assistant",
              let content = message["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              message["tool_calls"] == nil || message["tool_calls"] is NSNull,
              message["function_call"] == nil || message["function_call"] is NSNull,
              message["refusal"] == nil || message["refusal"] is NSNull,
              message["reasoning_content"] == nil
                || message["reasoning_content"] is String
                || message["reasoning_content"] is NSNull else {
            throw AdvisorProviderError.malformedEnvelope
        }
        return (model, content)
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AdvisorProviderError.malformedEnvelope
        }
        return value
    }

    private static func requireSuccess(_ status: Int) throws {
        switch status {
        case 200...299: return
        case 401: throw AdvisorProviderError.invalidKey
        case 402, 429: throw AdvisorProviderError.rateLimitedOrQuota
        case 403: throw AdvisorProviderError.permissionDenied
        case 408: throw AdvisorProviderError.timeout
        case 500...599: throw AdvisorProviderError.serviceUnavailable
        default: throw AdvisorProviderError.malformedEnvelope
        }
    }

    private static func requireActiveTask() throws {
        guard !Task.isCancelled else { throw AdvisorProviderError.cancelled }
    }

    private static func requireJSONContentType(_ response: HTTPResponse) throws {
        guard let raw = response.header(named: "Content-Type") else {
            throw AdvisorProviderError.malformedEnvelope
        }
        let mediaType = raw.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard mediaType.caseInsensitiveCompare("application/json") == .orderedSame else {
            throw AdvisorProviderError.malformedEnvelope
        }
    }

    private func mapCredential(_ error: Error) -> AdvisorProviderError {
        if error is CancellationError { return .cancelled }
        guard let error = error as? ProviderAPIKeyStoreError else { return .invalidKey }
        switch error {
        case .missing: return .missingKey
        case .accessDenied: return .permissionDenied
        case .malformed, .invalidProviderID: return .invalidKey
        case .storageUnavailable, .database: return .permissionDenied
        }
    }

    private func mapHTTP(_ error: Error) -> AdvisorProviderError {
        if error is CancellationError { return .cancelled }
        guard let error = error as? HTTPClientError else { return .networkUnavailable }
        switch error {
        case .timeout: return .timeout
        case .cancelled: return .cancelled
        case .responseTooLarge: return .responseTooLarge
        case .transportUnavailable: return .networkUnavailable
        case .invalidResponse: return .serviceUnavailable
        }
    }
}

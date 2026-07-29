import Foundation

struct OpenAIResponsesAdvisorProvider: AdvisorCandidateProviding, Sendable {
    let providerID = OpenAIAdvisorConfiguration.providerID

    private let credentials: any AdvisorCredentialManaging
    private let httpClient: any HTTPClient
    private let requestFactory: OpenAIAdvisorRequestFactory

    init(
        credentials: any AdvisorCredentialManaging,
        httpClient: any HTTPClient = URLSessionHTTPClient(redirectPolicy: .rejectAll),
        requestFactory: OpenAIAdvisorRequestFactory = OpenAIAdvisorRequestFactory()
    ) {
        self.credentials = credentials
        self.httpClient = httpClient
        self.requestFactory = requestFactory
    }

    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult {
        guard input.officialNewsItemIDs.isEmpty || !input.officialNewsFacts.isEmpty else {
            throw AdvisorProviderError.invalidCandidate
        }
        try Self.requireActiveTask()
        let key: String
        do { key = try await AdvisorCredentialBackgroundAccess.apiKey(in: credentials) }
        catch { throw mapCredential(error) }
        try Self.requireActiveTask()
        let request = try requestFactory.make(input: input, apiKey: key)
        try Self.requireActiveTask()
        let response: HTTPResponse
        do { response = try await httpClient.send(request, timeout: 90, maximumResponseBytes: 131_072) }
        catch { throw mapHTTP(error) }
        try Self.requireActiveTask()
        try Self.requireSuccess(response.statusCode)
        try Self.requireJSONContentType(response)
        let extracted = try Self.extractCandidate(from: response.body)
        guard extracted.model == OpenAIAdvisorConfiguration.requestModelID else {
            throw AdvisorProviderError.malformedEnvelope
        }
        let candidateData = Data(extracted.text.utf8)
        do {
            try StrictJSONPreflight.validate(candidateData, maximumBytes: 131_072)
            let candidate = try JSONDecoder().decode(AdvisorReportCandidate.self, from: candidateData)
            _ = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
            return AdvisorCandidateResult(
                candidate: candidate,
                providerID: providerID,
                requestModelID: OpenAIAdvisorConfiguration.requestModelID,
                responseModelID: extracted.model,
                promptVersion: OpenAIAdvisorRequestFactory.promptVersion
            )
        } catch let error as AdvisorProviderError { throw error }
        catch { throw AdvisorProviderError.invalidCandidate }
    }

    func testConnection() async throws {
        try Self.requireActiveTask()
        let key: String
        do { key = try await AdvisorCredentialBackgroundAccess.apiKey(in: credentials) }
        catch { throw mapCredential(error) }
        try Self.requireActiveTask()
        let connectionCheck = requestFactory.connectionCheck()
        var request = URLRequest(url: connectionCheck.endpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        try Self.requireActiveTask()
        let response: HTTPResponse
        do { response = try await httpClient.send(request, timeout: 30, maximumResponseBytes: 32_768) }
        catch { throw mapHTTP(error) }
        try Self.requireActiveTask()
        try Self.requireSuccess(response.statusCode)
        try Self.requireJSONContentType(response)
        do {
            try StrictJSONPreflight.validate(response.body, maximumBytes: 32_768)
            let object = try Self.object(response.body)
            switch connectionCheck.responseKind {
            case .modelDetail:
                try Self.validateModelDetail(object)
            case .modelList:
                try Self.validateModelList(object)
            }
        } catch let error as AdvisorProviderError { throw error }
        catch { throw AdvisorProviderError.malformedEnvelope }
    }

    private static func validateModelDetail(_ object: [String: Any]) throws {
        guard Set(object.keys).isSubset(of: ["id", "object", "created", "owned_by"]),
              object["id"] as? String == OpenAIAdvisorConfiguration.requestModelID,
              object["object"] as? String == "model" else {
            throw AdvisorProviderError.malformedEnvelope
        }
    }

    private static func validateModelList(_ object: [String: Any]) throws {
        let allowedRootKeys: Set<String> = [
            "object", "data", "first_id", "last_id", "has_more",
        ]
        guard Set(object.keys).isSubset(of: allowedRootKeys),
              object["object"] as? String == "list",
              let data = object["data"] as? [Any],
              data.count <= 1_000 else {
            throw AdvisorProviderError.malformedEnvelope
        }
        var foundRequestedModel = false
        for rawModel in data {
            guard let model = rawModel as? [String: Any],
                  Set(model.keys).isSubset(
                    of: [
                        "id", "object", "created", "owned_by",
                        "type", "created_at", "display_name",
                    ]
                  ),
                  let id = model["id"] as? String,
                  isBoundedIdentifier(id) else {
                throw AdvisorProviderError.malformedEnvelope
            }
            let objectType = model["object"] as? String
            let compatibilityType = model["type"] as? String
            guard objectType == "model" || compatibilityType == "model",
                  model["object"] == nil || objectType == "model",
                  model["type"] == nil || compatibilityType == "model" else {
                throw AdvisorProviderError.malformedEnvelope
            }
            if id == OpenAIAdvisorConfiguration.requestModelID {
                foundRequestedModel = true
            }
        }
        guard foundRequestedModel else {
            throw AdvisorProviderError.malformedEnvelope
        }
    }

    private static func extractCandidate(from data: Data) throws -> (model: String, text: String) {
        do { try StrictJSONPreflight.validate(data, maximumBytes: 131_072) }
        catch StrictJSONPreflightError.tooLarge { throw AdvisorProviderError.responseTooLarge }
        catch { throw AdvisorProviderError.malformedEnvelope }
        let root = try object(data)
        let allowedRoot: Set<String> = [
            "id", "object", "created_at", "completed_at", "status", "background", "billing", "error",
            "frequency_penalty", "moderation", "presence_penalty",
            "incomplete_details", "instructions", "max_output_tokens", "max_tool_calls",
            "model", "output", "parallel_tool_calls", "previous_response_id", "prompt",
            "prompt_cache_key", "prompt_cache_retention", "reasoning",
            "safety_identifier", "service_tier", "store",
            "temperature", "text", "tool_choice", "tools", "top_logprobs", "top_p",
            "tool_usage", "truncation", "usage", "user", "metadata"
        ]
        guard Set(root.keys).isSubset(of: allowedRoot), root["status"] as? String == "completed",
              root["error"] == nil || root["error"] is NSNull,
              root["incomplete_details"] == nil || root["incomplete_details"] is NSNull,
              let model = root["model"] as? String,
              let output = root["output"] as? [Any] else {
            if let status = root["status"] as? String, status != "completed" {
                throw AdvisorProviderError.incompleteResponse
            }
            throw AdvisorProviderError.malformedEnvelope
        }
        try validateCompletedState(root)
        var texts: [String] = []
        for rawItem in output {
            guard let item = rawItem as? [String: Any], let type = item["type"] as? String else {
                throw AdvisorProviderError.malformedEnvelope
            }
            if type == "reasoning" {
                try validateReasoningItem(item)
                continue
            }
            guard type == "message",
                  Set(item.keys).isSubset(
                    of: ["type", "id", "status", "role", "content", "phase"]
                  ),
                  item["status"] as? String == "completed", item["role"] as? String == "assistant",
                  item["phase"] == nil || item["phase"] as? String == "final_answer",
                  let content = item["content"] as? [Any], content.count == 1,
                  let part = content.first as? [String: Any], let partType = part["type"] as? String else {
                throw AdvisorProviderError.malformedEnvelope
            }
            if partType == "refusal" { throw AdvisorProviderError.refusal }
            guard partType == "output_text", Set(part.keys).isSubset(of: ["type", "text", "annotations", "logprobs"]),
                  let text = part["text"] as? String,
                  (part["annotations"] == nil || isEmptyArray(part["annotations"])),
                  (part["logprobs"] == nil || isEmptyArray(part["logprobs"])) else {
                throw AdvisorProviderError.malformedEnvelope
            }
            texts.append(text)
        }
        guard texts.count == 1 else { throw AdvisorProviderError.malformedEnvelope }
        return (model, texts[0])
    }

    private static func validateCompletedState(_ root: [String: Any]) throws {
        if let object = root["object"], object as? String != "response" {
            throw AdvisorProviderError.malformedEnvelope
        }
        if let store = root["store"], !isStrictFalse(store) {
            throw AdvisorProviderError.malformedEnvelope
        }
        if let background = root["background"], !isStrictFalse(background) {
            throw AdvisorProviderError.malformedEnvelope
        }
        if let previous = root["previous_response_id"], !(previous is NSNull) {
            throw AdvisorProviderError.malformedEnvelope
        }
        if let tools = root["tools"], !isEmptyArray(tools) {
            throw AdvisorProviderError.malformedEnvelope
        }
    }

    private static func validateReasoningItem(_ item: [String: Any]) throws {
        guard Set(item.keys).isSubset(
                of: [
                    "type", "id", "summary", "status",
                    "content", "encrypted_content",
                ]
              ),
              let id = item["id"] as? String, isBoundedIdentifier(id),
              let summary = item["summary"] as? [Any], summary.count <= 16,
              item["status"] == nil || item["status"] as? String == "completed",
              item["content"] == nil || isEmptyArray(item["content"]),
              isAllowedEncryptedReasoning(item["encrypted_content"]) else {
            throw AdvisorProviderError.malformedEnvelope
        }
        var summaryBytes = 0
        for raw in summary {
            guard let value = raw as? [String: Any], Set(value.keys) == ["type", "text"],
                  value["type"] as? String == "summary_text", let text = value["text"] as? String,
                  text.utf8.count <= 16_384 else {
                throw AdvisorProviderError.malformedEnvelope
            }
            summaryBytes += text.utf8.count
            guard summaryBytes <= 32_768 else { throw AdvisorProviderError.malformedEnvelope }
        }
    }

    private static func isBoundedIdentifier(_ value: String) -> Bool {
        (1...128).contains(value.utf8.count)
            && value.rangeOfCharacter(from: .controlCharacters) == nil
            && value.rangeOfCharacter(from: .newlines) == nil
    }

    private static func isStrictFalse(_ value: Any) -> Bool {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return !number.boolValue
    }

    private static func isEmptyArray(_ value: Any?) -> Bool {
        (value as? [Any])?.isEmpty == true
    }

    private static func isAllowedEncryptedReasoning(_ value: Any?) -> Bool {
        if value == nil || value is NSNull {
            return true
        }
        guard let value = value as? String else {
            return false
        }
        return !value.isEmpty && value.utf8.count <= 131_072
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
        case 403: throw AdvisorProviderError.permissionDenied
        case 408: throw AdvisorProviderError.timeout
        case 429: throw AdvisorProviderError.rateLimitedOrQuota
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

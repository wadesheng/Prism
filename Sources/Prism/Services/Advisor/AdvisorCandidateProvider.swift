import Foundation

public enum AdvisorProviderError: Error, Equatable, Sendable {
    case providerNotSelected, missingKey, invalidKey, permissionDenied, rateLimitedOrQuota
    case timeout, networkUnavailable, serviceUnavailable, refusal
    case incompleteResponse, responseTooLarge, malformedEnvelope
    case invalidCandidate, cancelled
}

public enum AdvisorGenerationSource: String, Codable, Equatable, Sendable {
    case providerResponse
    case localValidatedFallback
}

public struct AdvisorCandidateResult: Sendable {
    public let candidate: AdvisorReportCandidate
    public let providerID: String
    public let requestModelID: String
    public let responseModelID: String
    public let promptVersion: Int
    public let generationSource: AdvisorGenerationSource

    init(
        candidate: AdvisorReportCandidate,
        providerID: String = OpenAIAdvisorConfiguration.providerID,
        requestModelID: String,
        responseModelID: String,
        promptVersion: Int,
        generationSource: AdvisorGenerationSource = .providerResponse
    ) {
        self.candidate = candidate
        self.providerID = providerID
        self.requestModelID = requestModelID
        self.responseModelID = responseModelID
        self.promptVersion = promptVersion
        self.generationSource = generationSource
    }
}

public protocol AdvisorCandidateProviding: Sendable {
    var providerID: String { get }
    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult
    func testConnection() async throws
}

public extension AdvisorCandidateProviding {
    var providerID: String { OpenAIAdvisorConfiguration.providerID }
}

struct SelectedAdvisorCandidateProvider: AdvisorCandidateProviding, Sendable {
    let selection: CloudAdvisorProviderSelectionState
    let openAI: any AdvisorCandidateProviding
    let deepSeek: any AdvisorCandidateProviding

    var providerID: String { selection.selectedProvider()?.rawValue ?? "" }

    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult {
        try await selectedProvider().generateCandidate(for: input)
    }

    func testConnection() async throws {
        try await selectedProvider().testConnection()
    }

    private func selectedProvider() throws -> any AdvisorCandidateProviding {
        switch selection.selectedProvider() {
        case .openAIResponses: openAI
        case .deepSeekChatCompletions: deepSeek
        case nil: throw AdvisorProviderError.providerNotSelected
        }
    }
}

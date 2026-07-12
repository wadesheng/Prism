import Foundation

public enum AdvisorProviderError: Error, Equatable, Sendable {
    case missingKey, invalidKey, permissionDenied, rateLimitedOrQuota
    case timeout, networkUnavailable, serviceUnavailable, refusal
    case incompleteResponse, responseTooLarge, malformedEnvelope
    case invalidCandidate, cancelled
}

public struct AdvisorCandidateResult: Sendable {
    public let candidate: AdvisorReportCandidate
    public let requestModelID: String
    public let responseModelID: String
    public let promptVersion: Int

    init(candidate: AdvisorReportCandidate, requestModelID: String, responseModelID: String, promptVersion: Int) {
        self.candidate = candidate
        self.requestModelID = requestModelID
        self.responseModelID = responseModelID
        self.promptVersion = promptVersion
    }
}

public protocol AdvisorCandidateProviding: Sendable {
    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult
    func testConnection() async throws
}

import Foundation

public struct AdvisorReportReadAnchor: Equatable, Sendable {
    let storageIdentity: String
    let generation: Int
    let ciphertextDigest: Data?
    let previousEnvelopeDigest: String?
    let authenticationCode: Data
}

public struct AdvisorReportWriteReceipt: Equatable, Sendable {
    let storageIdentity: String
    let beforeGeneration: Int
    let beforeCiphertextDigest: Data?
    let previousEnvelopeDigest: String?
    let afterGeneration: Int
    let afterCiphertextDigest: Data
    let authenticationCode: Data
}

public struct AdvisorReportRepositorySnapshot: Equatable, Sendable {
    public let report: StoredLatestAdvisorReport?
    public let anchor: AdvisorReportReadAnchor

    init(report: StoredLatestAdvisorReport?, anchor: AdvisorReportReadAnchor) {
        self.report = report
        self.anchor = anchor
    }
}

public protocol LatestAdvisorReportRepository: Sendable {
    func snapshot() async throws -> AdvisorReportRepositorySnapshot
    func load() async throws -> StoredLatestAdvisorReport?
    @discardableResult
    func save(_ report: AdvisorReport) async throws -> AdvisorReportWriteReceipt
    @discardableResult
    func save(_ stored: StoredLatestAdvisorReport) async throws -> AdvisorReportWriteReceipt
    @discardableResult
    func save(
        _ stored: StoredLatestAdvisorReport,
        expected anchor: AdvisorReportReadAnchor
    ) async throws -> AdvisorReportWriteReceipt
    func rollback(
        expected receipt: AdvisorReportWriteReceipt,
        restoring previous: StoredLatestAdvisorReport?
    ) async throws
    func clear() async throws
}

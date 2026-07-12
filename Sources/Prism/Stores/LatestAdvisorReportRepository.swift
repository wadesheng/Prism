import Foundation

public protocol LatestAdvisorReportRepository: Sendable {
    func load() async throws -> StoredLatestAdvisorReport?
    func save(_ report: AdvisorReport) async throws
    func clear() async throws
}

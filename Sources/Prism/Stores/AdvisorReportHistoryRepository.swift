import Foundation

protocol AdvisorReportHistoryRepository: Sendable {
    func append(_ record: AdvisorReportHistoryRecord) async throws
    func page(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage
    func page(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage
    func load(id: String) async throws -> AdvisorReportHistoryRecord?
    func latest() async throws -> AdvisorReportHistoryRecord?
    func count() async throws -> Int
    func ensureCapacity() async throws
    func remove(ids: [String]) async throws
}

extension AdvisorReportHistoryRepository {
    func remove(id: String) async throws {
        try await remove(ids: [id])
    }
}

enum AdvisorReportHistoryRepositoryError: Error, Equatable, Sendable {
    case invalidPage
    case invalidDeletion
    case capacityReached(maximumReports: Int)
    case duplicateRecord
    case notFound
    case unsupportedSchema(Int)
    case decryptionFailed
    case encryptionFailed
    case corruptState
    case recordTooLarge(maximumBytes: Int)
    case ciphertextTooLarge(maximumBytes: Int)
    case insecurePermissions
    case replayDetected
    case uncertainState
    case database(operation: String, code: Int32)
}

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
    func enumerateExportRecords(
        _ visit: @escaping @Sendable (AdvisorReportHistoryRecord) throws -> Void
    ) async throws
    func latest() async throws -> AdvisorReportHistoryRecord?
    func count() async throws -> Int
    func ensureCapacity() async throws
    func replaceAll(with records: [AdvisorReportHistoryRecord]) async throws
    func remove(ids: [String]) async throws
    func close() async
}

extension AdvisorReportHistoryRepository {
    func replaceAll(with records: [AdvisorReportHistoryRecord]) async throws {
        throw AdvisorReportHistoryRepositoryError.uncertainState
    }

    func close() async {}

    func remove(id: String) async throws {
        try await remove(ids: [id])
    }

    func enumerateExportRecords(
        _ visit: @escaping @Sendable (AdvisorReportHistoryRecord) throws -> Void
    ) async throws {
        var offset = 0
        var expectedGeneration: Int?
        var expectedTotal: Int?
        var visitedCount = 0
        repeat {
            let page = try await page(offset: offset, limit: 100)
            if let expectedGeneration, expectedGeneration != page.snapshotGeneration {
                throw AdvisorReportHistoryRepositoryError.uncertainState
            }
            if let expectedTotal, expectedTotal != page.totalCount {
                throw AdvisorReportHistoryRepositoryError.uncertainState
            }
            expectedGeneration = page.snapshotGeneration
            expectedTotal = page.totalCount
            for summary in page.reports {
                guard let record = try await load(id: summary.id) else {
                    throw AdvisorReportHistoryRepositoryError.notFound
                }
                try visit(record)
                visitedCount += 1
            }
            guard visitedCount <= EncryptedAdvisorReportHistoryRepository.maximumReports else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            guard let next = page.nextOffset else { break }
            guard next > offset else { throw AdvisorReportHistoryRepositoryError.corruptState }
            offset = next
        } while true
        guard visitedCount == expectedTotal ?? 0 else {
            throw AdvisorReportHistoryRepositoryError.uncertainState
        }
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
    case committedStateUncertain
    case database(operation: String, code: Int32)
}

import Foundation

enum AdvisorReportHistoryMigrationError: Error, Equatable {
    case verificationFailed
    case cleanupFailed
}

enum AdvisorReportHistoryMigrator {
    static func migrateIfNeeded(
        legacyRepository: any LatestAdvisorReportRepository,
        historyRepository: any AdvisorReportHistoryRepository,
        legacyFileURL: URL,
        fileManager: FileManager = .default
    ) async throws {
        guard fileManager.fileExists(atPath: legacyFileURL.path) else { return }
        guard let legacy = try await legacyRepository.load() else {
            try cleanupLegacyFiles(at: legacyFileURL, fileManager: fileManager)
            return
        }
        let record = try AdvisorReportHistoryRecord(migrating: legacy)
        if let existing = try await historyRepository.load(id: record.id) {
            guard existing == record else {
                throw AdvisorReportHistoryMigrationError.verificationFailed
            }
        } else {
            try await historyRepository.ensureCapacity()
            try await historyRepository.append(record)
            guard try await historyRepository.load(id: record.id) == record else {
                throw AdvisorReportHistoryMigrationError.verificationFailed
            }
        }
        try await legacyRepository.clear()
        try cleanupLegacyFiles(at: legacyFileURL, fileManager: fileManager)
    }

    private static func cleanupLegacyFiles(at url: URL, fileManager: FileManager) throws {
        do {
            let directory = url.deletingLastPathComponent()
            for candidate in [
                url,
                directory.appending(path: "advisor-latest.previous.enc"),
                directory.appending(path: ".advisor-latest.lock"),
            ] {
                if fileManager.fileExists(atPath: candidate.path) {
                    try fileManager.removeItem(at: candidate)
                }
            }
        } catch {
            throw AdvisorReportHistoryMigrationError.cleanupFailed
        }
    }
}

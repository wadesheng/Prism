import Foundation

enum LocalDiagnosticsRepositoryError: Error, Equatable, Sendable {
    case staleRevision(current: Int?, attempted: Int?)
    case invalidRevisionTransition(expected: Int?, proposed: Int)
    case clearUnsupported
}

protocol LocalDiagnosticsRepository: Sendable {
    func load() async throws -> LocalDiagnosticsHistory?
    func save(
        _ history: LocalDiagnosticsHistory,
        expectedRevision: Int?
    ) async throws
    func clear() async throws
}

extension LocalDiagnosticsRepository {
    func clear() async throws {
        throw LocalDiagnosticsRepositoryError.clearUnsupported
    }
}

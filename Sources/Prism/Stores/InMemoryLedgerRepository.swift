public actor InMemoryLedgerRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot

    public init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    public func load() async throws -> LedgerSnapshot {
        snapshot
    }

    public func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        guard self.snapshot.revision == expectedRevision else {
            throw LedgerRepositoryError.staleRevision(
                current: self.snapshot.revision,
                attempted: expectedRevision
            )
        }
        let (nextRevision, overflow) = expectedRevision.addingReportingOverflow(1)
        guard !overflow, snapshot.revision == nextRevision else {
            throw LedgerRepositoryError.invalidRevisionTransition(
                expected: expectedRevision,
                proposed: snapshot.revision
            )
        }
        self.snapshot = snapshot
    }

    func snapshotForTesting() -> LedgerSnapshot {
        snapshot
    }
}

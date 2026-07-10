public actor InMemoryLedgerRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot

    public init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    public func load() async throws -> LedgerSnapshot {
        snapshot
    }

    public func save(_ snapshot: LedgerSnapshot) async throws {
        guard snapshot.revision >= self.snapshot.revision else {
            throw LedgerRepositoryError.staleRevision(
                current: self.snapshot.revision,
                attempted: snapshot.revision
            )
        }
        if snapshot.revision == self.snapshot.revision {
            guard snapshot == self.snapshot else {
                throw LedgerRepositoryError.conflict(revision: snapshot.revision)
            }
            return
        }
        self.snapshot = snapshot
    }

    func snapshotForTesting() -> LedgerSnapshot {
        snapshot
    }
}

import Foundation

struct LedgerWorkspaceEntry: Equatable, Sendable {
    let id: UUID
    let name: String
    let isArchived: Bool
}

enum LedgerTargetUnavailableReason: Equatable, Sendable {
    case archived(name: String)
    case missing
}

enum LedgerTargetOutcome: Equatable, Sendable {
    case selected(mode: LedgerWorkspaceMode, id: UUID, name: String)
    case unavailable(
        mode: LedgerWorkspaceMode,
        reason: LedgerTargetUnavailableReason
    )
}

struct LedgerTargetResolution: Equatable, Sendable {
    let query: String
    let selectedID: UUID?
    let outcome: LedgerTargetOutcome
}

struct LedgerWorkspaceNavigator: Sendable {
    func resolveTarget(
        id: UUID,
        mode: LedgerWorkspaceMode,
        entries: [LedgerWorkspaceEntry],
        visibleIDs: [UUID],
        currentQuery: String
    ) -> LedgerTargetResolution {
        if let target = entries.first(where: { $0.id == id && !$0.isArchived }) {
            let query = visibleIDs.contains(id) ? currentQuery : target.name
            return LedgerTargetResolution(
                query: query,
                selectedID: id,
                outcome: .selected(mode: mode, id: id, name: target.name)
            )
        }

        let reason: LedgerTargetUnavailableReason
        if let archived = entries.first(where: { $0.id == id }) {
            reason = .archived(name: archived.name)
        } else {
            reason = .missing
        }
        return LedgerTargetResolution(
            query: currentQuery,
            selectedID: visibleIDs.first,
            outcome: .unavailable(mode: mode, reason: reason)
        )
    }

    func reconciledTargetOutcome(
        _ outcome: LedgerTargetOutcome?,
        currentMode: LedgerWorkspaceMode,
        selectedID: UUID?,
        entries: [LedgerWorkspaceEntry]
    ) -> LedgerTargetOutcome? {
        if case let .unavailable(mode, _) = outcome {
            return mode == currentMode ? outcome : nil
        }
        guard case let .selected(mode, targetID, _) = outcome else {
            return outcome
        }
        guard mode == currentMode else { return nil }
        guard let entry = entries.first(where: { $0.id == targetID }) else {
            return .unavailable(mode: mode, reason: .missing)
        }
        if entry.isArchived {
            return .unavailable(
                mode: mode,
                reason: .archived(name: entry.name)
            )
        }
        guard selectedID == targetID else { return nil }
        return .selected(mode: mode, id: targetID, name: entry.name)
    }
}

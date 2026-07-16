import Foundation
import Observation

struct WorkspaceScrollAnchor: RawRepresentable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }
}

struct FinancialReminderID: RawRepresentable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }
}

extension WorkspaceScrollAnchor {
    private static let reminderPrefix = "reminder:"

    static func reminder(_ id: FinancialReminderID) -> Self {
        Self("\(reminderPrefix)\(id.rawValue)")
    }

    var reminderID: FinancialReminderID? {
        guard rawValue.hasPrefix(Self.reminderPrefix) else { return nil }
        let reminderID = String(rawValue.dropFirst(Self.reminderPrefix.count))
        guard !reminderID.isEmpty else { return nil }
        return FinancialReminderID(reminderID)
    }
}

struct PeriodicReportTargetID: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

struct NewsEventTargetID: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

struct DataQualityIssueTargetID: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

enum LedgerWorkspaceMode: String, CaseIterable, Hashable, Sendable {
    case accounts = "账户"
    case assets = "资产"
    case liabilities = "负债"
}

enum WorkspaceTarget: Equatable, Sendable {
    case asset(UUID)
    case account(UUID)
    case liability(UUID)
    case financialGoal(UUID)
    case actionPlan(UUID)
    case periodicReport(PeriodicReportTargetID)
    case newsEvent(NewsEventTargetID)
    case dataQualityIssue(DataQualityIssueTargetID)

    var section: AppSection {
        switch self {
        case .asset, .account, .liability: .assets
        case .financialGoal, .actionPlan: .plans
        case .periodicReport: .reports
        case .newsEvent: .intelligence
        case .dataQualityIssue: .dataQuality
        }
    }

    var ledgerMode: LedgerWorkspaceMode? {
        switch self {
        case .asset: .assets
        case .account: .accounts
        case .liability: .liabilities
        case .financialGoal, .actionPlan, .periodicReport, .newsEvent,
             .dataQualityIssue: nil
        }
    }
}

struct WorkspaceReturnContext: Equatable, Sendable {
    let section: AppSection
    let ledgerMode: LedgerWorkspaceMode?
    let query: String
    let scrollAnchor: WorkspaceScrollAnchor?
}

@MainActor
@Observable
final class WorkspaceSession {
    private(set) var section: AppSection
    private(set) var ledgerMode: LedgerWorkspaceMode
    private(set) var pendingTarget: WorkspaceTarget?
    private(set) var returnContext: WorkspaceReturnContext?
    private(set) var reminderFilter: FinancialReminderFilter
    private(set) var selectedReminderID: FinancialReminderID?
    private var queries: [AppSection: String]
    private var ledgerQueries: [LedgerWorkspaceMode: String]
    private var ledgerSelections: [LedgerWorkspaceMode: UUID]
    private var scrollAnchors: [AppSection: WorkspaceScrollAnchor]

    init(section: AppSection = .initial) {
        self.section = AppSection.sidebarSections.contains(section) ? section : .initial
        self.ledgerMode = .assets
        self.pendingTarget = nil
        self.returnContext = nil
        self.reminderFilter = .all
        self.selectedReminderID = nil
        self.queries = [:]
        self.ledgerQueries = [:]
        self.ledgerSelections = [:]
        self.scrollAnchors = [:]
    }

    var currentQuery: String {
        query(for: section)
    }

    var currentScrollAnchor: WorkspaceScrollAnchor? {
        scrollAnchors[section]
    }

    func query(for section: AppSection) -> String {
        if section == .assets {
            return ledgerQueries[ledgerMode] ?? ""
        }
        return queries[section] ?? ""
    }

    func ledgerQuery(for mode: LedgerWorkspaceMode) -> String {
        ledgerQueries[mode] ?? ""
    }

    func selectSection(_ section: AppSection) {
        guard AppSection.sidebarSections.contains(section) else { return }
        self.section = section
        pendingTarget = nil
        returnContext = nil
    }

    func updateCurrentQuery(_ query: String) {
        updateQuery(query, for: section)
    }

    func updateQuery(_ query: String, for section: AppSection) {
        guard AppSection.sidebarSections.contains(section) else { return }
        if section == .assets {
            updateLedgerQuery(query, for: ledgerMode)
            return
        }
        queries[section] = query
    }

    func updateLedgerQuery(_ query: String, for mode: LedgerWorkspaceMode) {
        ledgerQueries[mode] = query
    }

    func selectLedgerMode(_ mode: LedgerWorkspaceMode) {
        ledgerMode = mode
    }

    func selectedLedgerItemID(for mode: LedgerWorkspaceMode) -> UUID? {
        ledgerSelections[mode]
    }

    func selectLedgerItem(id: UUID?, in mode: LedgerWorkspaceMode) {
        ledgerSelections[mode] = id
    }

    func updateCurrentScrollAnchor(_ anchor: WorkspaceScrollAnchor?) {
        scrollAnchors[section] = anchor
    }

    func updateReminderFilter(_ filter: FinancialReminderFilter) {
        reminderFilter = filter
    }

    func selectReminder(id: FinancialReminderID?) {
        selectedReminderID = id
    }

    func drillDown(to target: WorkspaceTarget) {
        returnContext = WorkspaceReturnContext(
            section: section,
            ledgerMode: section == .assets ? ledgerMode : nil,
            query: currentQuery,
            scrollAnchor: currentScrollAnchor
        )
        section = target.section
        if let targetMode = target.ledgerMode {
            ledgerMode = targetMode
        }
        pendingTarget = target
    }

    func drillDownFromReminder(id: FinancialReminderID, to target: WorkspaceTarget) {
        selectReminder(id: id)
        updateCurrentScrollAnchor(.reminder(id))
        drillDown(to: target)
    }

    func consumePendingTarget(for section: AppSection) -> WorkspaceTarget? {
        guard section == self.section,
              let pendingTarget,
              pendingTarget.section == section else { return nil }
        self.pendingTarget = nil
        return pendingTarget
    }

    @discardableResult
    func returnToSource() -> Bool {
        guard let returnContext else { return false }
        if returnContext.section == .assets,
           let sourceMode = returnContext.ledgerMode {
            ledgerMode = sourceMode
            ledgerQueries[sourceMode] = returnContext.query
        } else {
            queries[returnContext.section] = returnContext.query
        }
        scrollAnchors[returnContext.section] = returnContext.scrollAnchor
        section = returnContext.section
        pendingTarget = nil
        self.returnContext = nil
        return true
    }
}

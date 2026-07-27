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

enum PlansWorkspaceMode: String, CaseIterable, Hashable, Sendable {
    case goals = "财务目标"
    case actions = "行动计划"
    case wealth = "长期财富"
}

enum IntelligenceWorkspaceSelection: Hashable, Sendable {
    case todayBrief
    case event(NewsEventTargetID)
}

enum IntelligenceEventFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case unread
    case all

    var id: String { rawValue }
    var title: String { self == .unread ? "未读" : "全部" }

    func includes(
        _ id: NewsEventTargetID,
        readEventIDs: Set<NewsEventTargetID>,
        temporarilyRetainedReadEventID: NewsEventTargetID?
    ) -> Bool {
        self == .all
            || !readEventIDs.contains(id)
            || temporarilyRetainedReadEventID == id
    }
}

enum WorkspaceTarget: Equatable, Sendable {
    case asset(UUID)
    case account(UUID)
    case liability(UUID)
    case financialGoal(UUID)
    case actionPlan(UUID)
    case longTermScenario(UUID)
    case longTermProjection(UUID)
    case periodicReport(PeriodicReportTargetID)
    case newsEvent(NewsEventTargetID)
    case dataQualityIssue(DataQualityIssueTargetID)

    var section: AppSection {
        switch self {
        case .asset, .account, .liability: .assets
        case .financialGoal, .actionPlan,
             .longTermScenario, .longTermProjection: .plans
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
        case .financialGoal, .actionPlan, .longTermScenario,
             .longTermProjection, .periodicReport, .newsEvent,
             .dataQualityIssue: nil
        }
    }

    var plansMode: PlansWorkspaceMode? {
        switch self {
        case .financialGoal: .goals
        case .actionPlan: .actions
        case .longTermScenario, .longTermProjection:
            .wealth
        case .asset, .account, .liability, .periodicReport, .newsEvent,
             .dataQualityIssue: nil
        }
    }

    var plansItemID: UUID? {
        switch self {
        case let .financialGoal(id),
             let .actionPlan(id),
             let .longTermScenario(id),
             let .longTermProjection(id):
            id
        case .asset, .account, .liability, .periodicReport, .newsEvent,
             .dataQualityIssue: nil
        }
    }
}

struct WorkspaceReturnContext: Equatable, Sendable {
    let section: AppSection
    let ledgerMode: LedgerWorkspaceMode?
    let plansMode: PlansWorkspaceMode?
    let query: String
    let scrollAnchor: WorkspaceScrollAnchor?
}

@MainActor
@Observable
final class WorkspaceSession {
    private(set) var section: AppSection
    private(set) var ledgerMode: LedgerWorkspaceMode
    private(set) var plansMode: PlansWorkspaceMode
    private(set) var pendingTarget: WorkspaceTarget?
    private(set) var returnContext: WorkspaceReturnContext?
    private(set) var reminderFilter: FinancialReminderFilter
    private(set) var selectedReminderID: FinancialReminderID?
    private(set) var intelligenceSelection: IntelligenceWorkspaceSelection
    private(set) var intelligenceFilter: IntelligenceEventFilter
    private(set) var temporarilyRetainedReadEventID: NewsEventTargetID?
    private var queries: [AppSection: String]
    private var ledgerQueries: [LedgerWorkspaceMode: String]
    private var ledgerSelections: [LedgerWorkspaceMode: UUID]
    private var plansQueries: [PlansWorkspaceMode: String]
    private var plansSelections: [PlansWorkspaceMode: UUID]
    private var scrollAnchors: [AppSection: WorkspaceScrollAnchor]

    init(section: AppSection = .initial) {
        self.section = AppSection.sidebarSections.contains(section) ? section : .initial
        self.ledgerMode = .assets
        self.plansMode = .goals
        self.pendingTarget = nil
        self.returnContext = nil
        self.reminderFilter = .all
        self.selectedReminderID = nil
        self.intelligenceSelection = .todayBrief
        self.intelligenceFilter = .all
        self.temporarilyRetainedReadEventID = nil
        self.queries = [:]
        self.ledgerQueries = [:]
        self.ledgerSelections = [:]
        self.plansQueries = [:]
        self.plansSelections = [:]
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
        if section == .plans {
            return plansQueries[plansMode] ?? ""
        }
        return queries[section] ?? ""
    }

    func ledgerQuery(for mode: LedgerWorkspaceMode) -> String {
        ledgerQueries[mode] ?? ""
    }

    func plansQuery(for mode: PlansWorkspaceMode) -> String {
        plansQueries[mode] ?? ""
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
        if section == .plans {
            updatePlansQuery(query, for: plansMode)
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

    func selectPlansMode(_ mode: PlansWorkspaceMode) {
        plansMode = mode
    }

    func selectedLedgerItemID(for mode: LedgerWorkspaceMode) -> UUID? {
        ledgerSelections[mode]
    }

    func selectLedgerItem(id: UUID?, in mode: LedgerWorkspaceMode) {
        ledgerSelections[mode] = id
    }

    func selectedPlansItemID(for mode: PlansWorkspaceMode) -> UUID? {
        plansSelections[mode]
    }

    func selectPlansItem(id: UUID?, in mode: PlansWorkspaceMode) {
        plansSelections[mode] = id
    }

    func updatePlansQuery(_ query: String, for mode: PlansWorkspaceMode) {
        plansQueries[mode] = query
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

    func selectIntelligenceItem(_ selection: IntelligenceWorkspaceSelection?) {
        let selection = selection ?? .todayBrief
        guard intelligenceSelection != selection else { return }
        temporarilyRetainedReadEventID = nil
        intelligenceSelection = selection
    }

    func updateIntelligenceFilter(_ filter: IntelligenceEventFilter) {
        guard intelligenceFilter != filter else { return }
        temporarilyRetainedReadEventID = nil
        intelligenceFilter = filter
    }

    func shouldIncludeNewsEvent(
        _ id: NewsEventTargetID,
        readEventIDs: Set<NewsEventTargetID>
    ) -> Bool {
        intelligenceFilter.includes(
            id,
            readEventIDs: readEventIDs,
            temporarilyRetainedReadEventID: temporarilyRetainedReadEventID
        )
    }

    @discardableResult
    func confirmNewsEventDetailVisible(
        _ id: NewsEventTargetID,
        visibleEventIDs: Set<NewsEventTargetID>
    ) -> Bool {
        guard intelligenceSelection == .event(id),
              visibleEventIDs.contains(id) else { return false }
        if intelligenceFilter == .unread {
            temporarilyRetainedReadEventID = id
        }
        return true
    }

    func reconcileIntelligenceSelection(
        visibleEventIDs: Set<NewsEventTargetID>
    ) {
        guard case .event(let id) = intelligenceSelection,
              !visibleEventIDs.contains(id) else { return }
        selectIntelligenceItem(.todayBrief)
    }

    func beginIntelligenceVisit(
        readEventIDs: Set<NewsEventTargetID>
    ) {
        temporarilyRetainedReadEventID = nil
        guard intelligenceFilter == .unread,
              case .event(let id) = intelligenceSelection,
              readEventIDs.contains(id) else { return }
        intelligenceSelection = .todayBrief
    }

    func endIntelligenceVisit() {
        temporarilyRetainedReadEventID = nil
    }

    func drillDown(to target: WorkspaceTarget) {
        returnContext = WorkspaceReturnContext(
            section: section,
            ledgerMode: section == .assets ? ledgerMode : nil,
            plansMode: section == .plans ? plansMode : nil,
            query: currentQuery,
            scrollAnchor: currentScrollAnchor
        )
        section = target.section
        if let targetMode = target.ledgerMode {
            ledgerMode = targetMode
        }
        if let targetMode = target.plansMode {
            plansMode = targetMode
            plansSelections[targetMode] = target.plansItemID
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
        } else if returnContext.section == .plans,
                  let sourceMode = returnContext.plansMode {
            plansMode = sourceMode
            plansQueries[sourceMode] = returnContext.query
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

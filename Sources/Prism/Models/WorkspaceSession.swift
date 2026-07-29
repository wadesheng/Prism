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

struct DataCompletionItemID:
    RawRepresentable,
    Hashable,
    Sendable
{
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
    private static let dataCompletionPrefix =
        "data-completion:"

    static func reminder(_ id: FinancialReminderID) -> Self {
        Self("\(reminderPrefix)\(id.rawValue)")
    }

    var reminderID: FinancialReminderID? {
        guard rawValue.hasPrefix(Self.reminderPrefix) else { return nil }
        let reminderID = String(rawValue.dropFirst(Self.reminderPrefix.count))
        guard !reminderID.isEmpty else { return nil }
        return FinancialReminderID(reminderID)
    }

    static func dataCompletion(
        _ id: DataCompletionItemID
    ) -> Self {
        Self(
            "\(dataCompletionPrefix)\(id.rawValue)"
        )
    }

    var dataCompletionID: DataCompletionItemID? {
        guard rawValue.hasPrefix(
            Self.dataCompletionPrefix
        ) else {
            return nil
        }
        let id = String(rawValue.dropFirst(
            Self.dataCompletionPrefix.count
        ))
        guard !id.isEmpty else { return nil }
        return DataCompletionItemID(id)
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
    case cash = "现金安全"
    case goals = "财务目标"
    case actions = "行动计划"
    case wealth = "长期财富"
}

enum AnalysisWorkspaceMode:
    String,
    CaseIterable,
    Hashable,
    Sendable
{
    case summary = "分析摘要"
    case localMetrics = "完整本地指标"
}

enum RecordsWorkspaceMode:
    String,
    CaseIterable,
    Identifiable,
    Hashable,
    Sendable
{
    case advisorReports = "顾问报告"
    case periodicReports = "周期报告"
    case intelligenceEvidence = "资讯证据"

    var id: String { rawValue }
}

enum AttentionWorkspaceMode:
    String,
    CaseIterable,
    Identifiable,
    Hashable,
    Sendable
{
    case all
    case dataCompletion

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部事项"
        case .dataCompletion: "数据补全"
        }
    }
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
    case assetValuation(UUID)
    case assetDetails(UUID)
    case account(UUID)
    case liability(UUID)
    case cashOccurrence(UUID)
    case cashSafety
    case stressScenarioInput
    case analysisInput(
        AnalysisInputEditorSection
    )
    case longTermPlanning
    case financialGoal(UUID)
    case actionPlan(UUID)
    case longTermScenario(UUID)
    case longTermProjection(UUID)
    case periodicReport(PeriodicReportTargetID)
    case newsEvent(NewsEventTargetID)
    case dataQualityIssue(DataQualityIssueTargetID)

    var section: AppSection {
        switch self {
        case .asset, .assetValuation, .assetDetails,
             .account, .liability:
            .assets
        case .cashOccurrence, .cashSafety:
            .plans
        case .stressScenarioInput,
             .analysisInput:
            .analysis
        case .longTermPlanning: .plans
        case .financialGoal, .actionPlan,
             .longTermScenario, .longTermProjection: .plans
        case .periodicReport: .reports
        case .newsEvent: .intelligence
        case .dataQualityIssue: .reminders
        }
    }

    var ledgerMode: LedgerWorkspaceMode? {
        switch self {
        case .asset, .assetValuation,
             .assetDetails: .assets
        case .account: .accounts
        case .liability: .liabilities
        case .cashOccurrence, .cashSafety,
             .stressScenarioInput, .analysisInput,
             .longTermPlanning, .financialGoal, .actionPlan,
             .longTermScenario, .longTermProjection,
             .periodicReport, .newsEvent,
             .dataQualityIssue: nil
        }
    }

    var plansMode: PlansWorkspaceMode? {
        switch self {
        case .cashSafety: .cash
        case .financialGoal: .goals
        case .actionPlan: .actions
        case .longTermPlanning, .longTermScenario,
             .longTermProjection:
            .wealth
        case .asset, .assetValuation, .assetDetails,
             .account, .liability,
             .cashOccurrence, .stressScenarioInput,
             .analysisInput,
             .periodicReport, .newsEvent,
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
        case .asset, .assetValuation, .assetDetails,
             .account, .liability,
             .cashOccurrence, .cashSafety,
             .stressScenarioInput, .analysisInput,
             .longTermPlanning,
             .periodicReport, .newsEvent,
             .dataQualityIssue: nil
        }
    }
}

struct FinancialReviewEvidenceRoute:
    Equatable,
    Sendable
{
    let subject: FinancialReviewSubject
    let cutoff: FinancialDate
    let timeZoneIdentifier: String
    let target: WorkspaceTarget

    init(
        subject: FinancialReviewSubject,
        cutoff: FinancialDate,
        timeZoneIdentifier: String = "GMT",
        target: WorkspaceTarget? = nil
    ) {
        self.subject = subject
        self.cutoff = cutoff
        self.timeZoneIdentifier =
            TimeZone(
                identifier:
                    timeZoneIdentifier
            ) == nil
                ? "GMT"
                : timeZoneIdentifier
        let defaultTarget:
            WorkspaceTarget =
            switch subject.kind {
            case .account:
                .account(subject.id)
            case .asset:
                .assetValuation(
                    subject.id
                )
            case .liability:
                .liability(subject.id)
            }
        self.target = target
            ?? defaultTarget
    }

    var cutoffLabel: String {
        String(
            format: "%04d-%02d-%02d",
            cutoff.year,
            cutoff.month,
            cutoff.day
        )
    }

    var timeZone: TimeZone {
        TimeZone(
            identifier: timeZoneIdentifier
        )!
    }

    func cutoffDate() -> Date? {
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(
            from: DateComponents(
                timeZone: timeZone,
                year: cutoff.year,
                month: cutoff.month,
                day: cutoff.day,
                // Midday avoids daylight-saving gaps at
                // local midnight while preserving the
                // date shown by the picker.
                hour: 12
            )
        )
    }
}

struct HistoricalExchangeRateSettingsRequest:
    Equatable,
    Hashable,
    Sendable
{
    let base: Currency
    let quote: Currency
    let cutoff: FinancialDate
    let timeZoneIdentifier: String

    init(
        base: Currency,
        quote: Currency,
        cutoff: FinancialDate,
        timeZoneIdentifier: String = "GMT"
    ) {
        self.base = base
        self.quote = quote
        self.cutoff = cutoff
        self.timeZoneIdentifier =
            TimeZone(
                identifier:
                    timeZoneIdentifier
            ) == nil
                ? "GMT"
                : timeZoneIdentifier
    }

    var cutoffLabel: String {
        String(
            format: "%04d-%02d-%02d",
            cutoff.year,
            cutoff.month,
            cutoff.day
        )
    }

    var timeZone: TimeZone {
        TimeZone(
            identifier: timeZoneIdentifier
        )!
    }

    func cutoffDate() -> Date? {
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(
            from: DateComponents(
                timeZone: timeZone,
                year: cutoff.year,
                month: cutoff.month,
                day: cutoff.day,
                hour: 12
            )
        )
    }
}

struct WorkspaceReturnContext: Equatable, Sendable {
    let section: AppSection
    let ledgerMode: LedgerWorkspaceMode?
    let plansMode: PlansWorkspaceMode?
    let analysisMode: AnalysisWorkspaceMode?
    let recordsMode: RecordsWorkspaceMode?
    let periodicReportID: PeriodicReportTargetID?
    let intelligenceSelection:
        IntelligenceWorkspaceSelection?
    let intelligenceFilter:
        IntelligenceEventFilter?
    let query: String
    let scrollAnchor: WorkspaceScrollAnchor?
}

@MainActor
@Observable
final class WorkspaceSession {
    private(set) var section: AppSection
    private(set) var ledgerMode: LedgerWorkspaceMode
    private(set) var plansMode: PlansWorkspaceMode
    private(set) var analysisMode:
        AnalysisWorkspaceMode
    private(set) var recordsMode:
        RecordsWorkspaceMode
    private(set) var selectedPeriodicReportID:
        PeriodicReportTargetID?
    private(set) var pendingTarget: WorkspaceTarget?
    private(set) var pendingFinancialReviewPeriod:
        FinancialReviewPeriod?
    private(set) var pendingFinancialReviewEvidenceRoute:
        FinancialReviewEvidenceRoute?
    private(set) var returnContext: WorkspaceReturnContext?
    private(set) var reminderFilter: FinancialReminderFilter
    private(set) var selectedReminderID: FinancialReminderID?
    private(set) var attentionMode: AttentionWorkspaceMode
    private(set) var selectedDataCompletionID:
        DataCompletionItemID?
    private(set) var dataCompletionDestination:
        DataCompletionDestination?
    private(set) var intelligenceSelection: IntelligenceWorkspaceSelection
    private(set) var intelligenceFilter: IntelligenceEventFilter
    private(set) var temporarilyRetainedReadEventID: NewsEventTargetID?
    private var queries: [AppSection: String]
    private var ledgerQueries: [LedgerWorkspaceMode: String]
    private var ledgerSelections: [LedgerWorkspaceMode: UUID]
    private var plansQueries: [PlansWorkspaceMode: String]
    private var plansSelections: [PlansWorkspaceMode: UUID]
    private var analysisQueries:
        [AnalysisWorkspaceMode: String]
    private var scrollAnchors: [AppSection: WorkspaceScrollAnchor]

    init(section: AppSection = .initial) {
        self.section =
            AppSection.routableSections
                .contains(section)
            ? section : .initial
        self.ledgerMode = .assets
        self.plansMode = .goals
        self.analysisMode = .summary
        self.recordsMode = .periodicReports
        self.selectedPeriodicReportID = nil
        self.pendingTarget = nil
        self.pendingFinancialReviewPeriod = nil
        self.pendingFinancialReviewEvidenceRoute = nil
        self.returnContext = nil
        self.reminderFilter = .all
        self.selectedReminderID = nil
        self.attentionMode = .all
        self.selectedDataCompletionID = nil
        self.dataCompletionDestination = nil
        self.intelligenceSelection = .todayBrief
        self.intelligenceFilter = .all
        self.temporarilyRetainedReadEventID = nil
        self.queries = [:]
        self.ledgerQueries = [:]
        self.ledgerSelections = [:]
        self.plansQueries = [:]
        self.plansSelections = [:]
        self.analysisQueries = [:]
        self.scrollAnchors = [:]
    }

    var currentQuery: String {
        if section == .analysis {
            return analysisQuery(for: analysisMode)
        }
        return query(for: section)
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

    func analysisQuery(
        for mode: AnalysisWorkspaceMode
    ) -> String {
        analysisQueries[mode] ?? ""
    }

    func selectSection(_ section: AppSection) {
        guard AppSection.routableSections.contains(section) else { return }
        self.section = section
        if section == .reminders {
            attentionMode = .all
        } else if section == .analysis {
            analysisMode = .summary
        } else if section == .intelligence {
            recordsMode = .intelligenceEvidence
        } else if section == .reports,
                  recordsMode
                    == .intelligenceEvidence {
            recordsMode = .periodicReports
        }
        pendingTarget = nil
        pendingFinancialReviewPeriod = nil
        pendingFinancialReviewEvidenceRoute = nil
        returnContext = nil
        dataCompletionDestination = nil
    }

    func updateCurrentQuery(_ query: String) {
        if section == .analysis {
            updateAnalysisQuery(
                query,
                for: analysisMode
            )
            return
        }
        updateQuery(query, for: section)
    }

    func updateQuery(_ query: String, for section: AppSection) {
        guard AppSection.routableSections.contains(section) else { return }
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

    func selectAnalysisMode(
        _ mode: AnalysisWorkspaceMode
    ) {
        analysisMode = mode
    }

    func selectRecordsMode(
        _ mode: RecordsWorkspaceMode
    ) {
        recordsMode = mode
        section = mode == .intelligenceEvidence
            ? .intelligence : .reports
        pendingTarget = nil
        pendingFinancialReviewPeriod = nil
        pendingFinancialReviewEvidenceRoute = nil
        returnContext = nil
    }

    func selectPeriodicReport(
        id: PeriodicReportTargetID?
    ) {
        selectedPeriodicReportID = id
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

    func updateAnalysisQuery(
        _ query: String,
        for mode: AnalysisWorkspaceMode
    ) {
        analysisQueries[mode] = query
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

    func selectAttentionMode(
        _ mode: AttentionWorkspaceMode
    ) {
        attentionMode = mode
    }

    func drillDownToDataCompletionCenter() {
        returnContext = makeReturnContext()
        section = .reminders
        attentionMode = .dataCompletion
        selectedDataCompletionID = nil
        scrollAnchors[.reminders] = nil
        pendingTarget = nil
        pendingFinancialReviewPeriod = nil
        pendingFinancialReviewEvidenceRoute = nil
        dataCompletionDestination = nil
    }

    func selectDataCompletion(
        id: DataCompletionItemID?
    ) {
        selectedDataCompletionID = id
    }

    func presentDataCompletion(
        _ destination: DataCompletionDestination
    ) {
        dataCompletionDestination = destination
    }

    func dismissDataCompletion() {
        dataCompletionDestination = nil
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
        returnContext = makeReturnContext()
        if case let .dataQualityIssue(issueID) =
            target {
            let itemID = DataCompletionItemID(
                issueID.rawValue
            )
            section = .reminders
            attentionMode = .dataCompletion
            selectedDataCompletionID = itemID
            scrollAnchors[.reminders] =
                .dataCompletion(itemID)
            pendingTarget = nil
            pendingFinancialReviewPeriod = nil
            pendingFinancialReviewEvidenceRoute = nil
            return
        }
        section = target.section
        if let targetMode = target.ledgerMode {
            ledgerMode = targetMode
        }
        if let targetMode = target.plansMode {
            plansMode = targetMode
            plansSelections[targetMode] = target.plansItemID
        }
        switch target {
        case let .periodicReport(reportID):
            recordsMode = .periodicReports
            selectedPeriodicReportID = reportID
            queries[.reports] = ""
        case let .newsEvent(eventID):
            recordsMode = .intelligenceEvidence
            intelligenceFilter = .all
            intelligenceSelection = .event(eventID)
            temporarilyRetainedReadEventID = nil
            queries[.intelligence] = ""
        default:
            break
        }
        pendingTarget = target
        pendingFinancialReviewPeriod = nil
        pendingFinancialReviewEvidenceRoute = nil
    }

    func drillDownFromReminder(id: FinancialReminderID, to target: WorkspaceTarget) {
        selectReminder(id: id)
        updateCurrentScrollAnchor(.reminder(id))
        drillDown(to: target)
    }

    func drillDownToReminder(
        id: FinancialReminderID
    ) {
        returnContext = makeReturnContext()
        section = .reminders
        attentionMode = .all
        selectedReminderID = id
        scrollAnchors[.reminders] = .reminder(id)
        pendingTarget = nil
        pendingFinancialReviewPeriod = nil
        pendingFinancialReviewEvidenceRoute = nil
        dataCompletionDestination = nil
    }

    func drillDownToPlansMode(
        _ mode: PlansWorkspaceMode
    ) {
        returnContext = makeReturnContext()
        section = .plans
        plansMode = mode
        pendingTarget = nil
        pendingFinancialReviewPeriod = nil
        pendingFinancialReviewEvidenceRoute = nil
    }

    func drillDownToRecordsMode(
        _ mode: RecordsWorkspaceMode
    ) {
        returnContext = makeReturnContext()
        section = mode == .intelligenceEvidence
            ? .intelligence : .reports
        recordsMode = mode
        pendingTarget = nil
        pendingFinancialReviewPeriod = nil
        pendingFinancialReviewEvidenceRoute = nil
    }

    func drillDownToFinancialReview(
        period: FinancialReviewPeriod
    ) {
        returnContext = makeReturnContext()
        section = .reminders
        attentionMode = .all
        pendingTarget = nil
        pendingFinancialReviewPeriod = period
        pendingFinancialReviewEvidenceRoute = nil
        dataCompletionDestination = nil
    }

    func drillDownToFinancialReviewEvidence(
        subject: FinancialReviewSubject,
        cutoff: FinancialDate,
        timeZoneIdentifier: String,
        target: WorkspaceTarget? = nil
    ) {
        let route = FinancialReviewEvidenceRoute(
            subject: subject,
            cutoff: cutoff,
            timeZoneIdentifier:
                timeZoneIdentifier,
            target: target
        )
        drillDown(to: route.target)
        pendingFinancialReviewEvidenceRoute =
            route
    }

    func consumePendingFinancialReviewPeriod()
        -> FinancialReviewPeriod?
    {
        defer {
            pendingFinancialReviewPeriod = nil
        }
        return pendingFinancialReviewPeriod
    }

    func consumePendingFinancialReviewEvidenceRoute(
        for subject: FinancialReviewSubject
    ) -> FinancialReviewEvidenceRoute? {
        guard let route =
                pendingFinancialReviewEvidenceRoute,
              route.subject == subject else {
            return nil
        }
        pendingFinancialReviewEvidenceRoute = nil
        return route
    }

    func consumePendingFinancialReviewEvidenceRoute(
        for target: WorkspaceTarget
    ) -> FinancialReviewEvidenceRoute? {
        guard let route =
                pendingFinancialReviewEvidenceRoute,
              route.target == target else {
            return nil
        }
        pendingFinancialReviewEvidenceRoute = nil
        return route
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
        } else if returnContext.section
                    == .analysis,
                  let sourceMode =
                    returnContext.analysisMode {
            analysisMode = sourceMode
            analysisQueries[sourceMode] =
                returnContext.query
        } else if returnContext.section
                    == .reports
                    || returnContext.section
                        == .intelligence {
            if let sourceMode =
                returnContext.recordsMode {
                recordsMode = sourceMode
            }
            selectedPeriodicReportID =
                returnContext.periodicReportID
            if let sourceSelection =
                returnContext
                    .intelligenceSelection {
                intelligenceSelection =
                    sourceSelection
            }
            if let sourceFilter =
                returnContext
                    .intelligenceFilter {
                intelligenceFilter =
                    sourceFilter
            }
            queries[returnContext.section] =
                returnContext.query
        } else {
            queries[returnContext.section] = returnContext.query
        }
        scrollAnchors[returnContext.section] = returnContext.scrollAnchor
        section = returnContext.section
        pendingTarget = nil
        pendingFinancialReviewPeriod = nil
        pendingFinancialReviewEvidenceRoute = nil
        self.returnContext = nil
        return true
    }

    private func makeReturnContext()
        -> WorkspaceReturnContext
    {
        let isRecordsWorkspace =
            section == .reports
            || section == .intelligence
        return WorkspaceReturnContext(
            section: section,
            ledgerMode:
                section == .assets
                    ? ledgerMode : nil,
            plansMode:
                section == .plans
                    ? plansMode : nil,
            analysisMode:
                section == .analysis
                    ? analysisMode : nil,
            recordsMode:
                isRecordsWorkspace
                    ? recordsMode : nil,
            periodicReportID:
                isRecordsWorkspace
                    ? selectedPeriodicReportID
                    : nil,
            intelligenceSelection:
                isRecordsWorkspace
                    ? intelligenceSelection
                    : nil,
            intelligenceFilter:
                isRecordsWorkspace
                    ? intelligenceFilter
                    : nil,
            query: currentQuery,
            scrollAnchor:
                currentScrollAnchor
        )
    }
}

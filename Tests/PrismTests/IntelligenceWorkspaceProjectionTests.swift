import Foundation
import Testing
@testable import Prism

@Suite("Intelligence workspace projection")
struct IntelligenceWorkspaceProjectionTests {
    @Test("Search stays independent from read filtering and repairs hidden selections")
    func searchAndUnreadFilteringStayIndependent() {
        let cashEvent = makeEvent(
            id: "cash-event",
            title: "现金工具规则更新",
            sourceName: "监管机构",
            reason: "涉及你的现金类资产"
        )
        let rateEvent = makeEvent(
            id: "rate-event",
            title: "Policy rate statement",
            sourceName: "Federal Reserve",
            reason: "涉及已启用主题“利率”"
        )
        let cashID = NewsEventTargetID(rawValue: cashEvent.id)

        let hiddenRead = IntelligenceWorkspaceProjection(
            events: [cashEvent, rateEvent],
            query: "现金",
            filter: .unread,
            readEventIDs: [cashID],
            temporarilyRetainedReadEventID: nil,
            selection: .event(cashID)
        )

        #expect(hiddenRead.searchResults.map(\.id) == [cashEvent.id])
        #expect(hiddenRead.visibleEvents.isEmpty)
        #expect(hiddenRead.selection == .todayBrief)

        let retainedRead = IntelligenceWorkspaceProjection(
            events: [cashEvent, rateEvent],
            query: "现金",
            filter: .unread,
            readEventIDs: [cashID],
            temporarilyRetainedReadEventID: cashID,
            selection: .event(cashID)
        )

        #expect(retainedRead.visibleEvents.map(\.id) == [cashEvent.id])
        #expect(retainedRead.selection == .event(cashID))

        let searchChanged = IntelligenceWorkspaceProjection(
            events: [cashEvent, rateEvent],
            query: "Federal",
            filter: .all,
            readEventIDs: [cashID],
            temporarilyRetainedReadEventID: nil,
            selection: .event(cashID)
        )

        #expect(searchChanged.visibleEvents.map(\.id) == [rateEvent.id])
        #expect(searchChanged.selection == .todayBrief)
    }

    @Test("Refresh keeps a visible selection and repairs a removed event")
    func refreshReconcilesSelection() {
        let firstEvent = makeEvent(id: "first", title: "First")
        let secondEvent = makeEvent(id: "second", title: "Second")
        let firstID = NewsEventTargetID(rawValue: firstEvent.id)

        let unchanged = IntelligenceWorkspaceProjection(
            events: [secondEvent, firstEvent],
            query: "",
            filter: .all,
            readEventIDs: [],
            temporarilyRetainedReadEventID: nil,
            selection: .event(firstID)
        )
        #expect(unchanged.selection == .event(firstID))

        let removed = IntelligenceWorkspaceProjection(
            events: [secondEvent],
            query: "",
            filter: .all,
            readEventIDs: [],
            temporarilyRetainedReadEventID: nil,
            selection: .event(firstID)
        )
        #expect(removed.selection == .todayBrief)
    }

    private func makeEvent(
        id: String,
        title: String,
        sourceName: String = "Official source",
        reason: String = "涉及你的现金类资产"
    ) -> IntelligenceEventCard {
        let publishedAt = Date(timeIntervalSince1970: 1_784_208_000)
        return IntelligenceEventCard(
            id: id,
            title: title,
            excerpt: "Bounded plain-text excerpt.",
            sourceID: "official.source",
            sourceName: sourceName,
            publishedAt: publishedAt,
            retrievedAt: publishedAt.addingTimeInterval(60),
            originalURL: URL(string: "https://example.com/original")!,
            termsURL: URL(string: "https://example.com/terms")!,
            attribution: "Source: Official source",
            licenseID: "official-display",
            permittedUse: .commercialDisplay,
            reason: reason,
            relationships: []
        )
    }
}

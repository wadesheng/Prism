import Foundation

struct IntelligenceWorkspaceProjection {
    let searchResults: [IntelligenceEventCard]
    let visibleEvents: [IntelligenceEventCard]
    let selection: IntelligenceWorkspaceSelection

    init(
        events: [IntelligenceEventCard],
        query: String,
        filter: IntelligenceEventFilter,
        readEventIDs: Set<NewsEventTargetID>,
        temporarilyRetainedReadEventID: NewsEventTargetID?,
        selection: IntelligenceWorkspaceSelection
    ) {
        searchResults = events.filter { event in
            WorkspaceSearch.matches(
                query: query,
                fields: [event.title, event.sourceName, event.reason]
            )
        }
        visibleEvents = searchResults.filter { event in
            let id = NewsEventTargetID(rawValue: event.id)
            return filter.includes(
                id,
                readEventIDs: readEventIDs,
                temporarilyRetainedReadEventID: temporarilyRetainedReadEventID
            )
        }
        if case .event(let id) = selection,
           !visibleEvents.contains(where: { $0.id == id.rawValue }) {
            self.selection = .todayBrief
        } else {
            self.selection = selection
        }
    }

    var visibleEventIDs: Set<NewsEventTargetID> {
        Set(visibleEvents.map { NewsEventTargetID(rawValue: $0.id) })
    }

    var selectedEvent: IntelligenceEventCard? {
        guard case .event(let id) = selection else { return nil }
        return visibleEvents.first { $0.id == id.rawValue }
    }
}

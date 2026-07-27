import Testing
@testable import Prism

@Suite("Command catalog")
struct PrismCommandCatalogTests {
    @Test("Catalog exposes stable navigation, operation, and review groups")
    func catalogShapeIsStable() {
        let items = PrismCommandCatalog.items(
            reminderCount: 3,
            actions: inertActions
        )

        #expect(items.count == 12)
        #expect(
            Array(items.prefix(5).map(\.id))
                == PrimaryWorkspace.allCases.map {
                    "workspace.\($0.rawValue)"
                }
        )
        #expect(items.filter { $0.group == "操作" }.count == 5)
        #expect(items.filter { $0.group == "复核" }.count == 2)
        #expect(
            items.first { $0.id == "review.reminders" }?.subtitle
                == "3 项由当前事实触发"
        )
    }

    @Test("Catalog commands delegate to their named actions")
    func catalogDelegatesActions() {
        var selectedWorkspace: PrimaryWorkspace?
        var invokedActions: [String] = []
        let items = PrismCommandCatalog.items(
            reminderCount: 0,
            actions: PrismCommandActions(
                selectWorkspace: { selectedWorkspace = $0 },
                addAsset: { invokedActions.append("addAsset") },
                importAssets: { invokedActions.append("importAssets") },
                reconcileAccount: {
                    invokedActions.append("reconcileAccount")
                },
                generateReport: {
                    invokedActions.append("generateReport")
                },
                refresh: { invokedActions.append("refresh") },
                openReminders: {
                    invokedActions.append("openReminders")
                },
                openDataQuality: {
                    invokedActions.append("openDataQuality")
                }
            )
        )

        items.first { $0.id == "workspace.wealth" }?.action()
        items.first { $0.id == "operation.reconcile" }?.action()
        items.first { $0.id == "review.quality" }?.action()

        #expect(selectedWorkspace == .wealth)
        #expect(invokedActions == ["reconcileAccount", "openDataQuality"])
    }

    private var inertActions: PrismCommandActions {
        PrismCommandActions(
            selectWorkspace: { _ in },
            addAsset: {},
            importAssets: {},
            reconcileAccount: {},
            generateReport: {},
            refresh: {},
            openReminders: {},
            openDataQuality: {}
        )
    }
}

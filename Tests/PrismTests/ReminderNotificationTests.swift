import Foundation
import Testing
@testable import Prism

@Suite("Privacy-preserving reminder notifications")
struct ReminderNotificationTests {
    @Test("Preferences default off, repair malformed values, and clamp delivery hour")
    @MainActor
    func preferences() throws {
        let suite = "prism-reminder-preferences-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("yes", forKey: ReminderPreferences.StorageKey.systemNotificationsEnabled)
        defaults.set(99, forKey: ReminderPreferences.StorageKey.deliveryHour)

        let repaired = ReminderPreferences(defaults: defaults)
        #expect(!repaired.systemNotificationsEnabled)
        #expect(repaired.deliveryHour == 9)

        defaults.set(true, forKey: ReminderPreferences.StorageKey.deliveryHour)
        #expect(ReminderPreferences(defaults: defaults).deliveryHour == 9)

        repaired.systemNotificationsEnabled = true
        repaired.deliveryHour = 18
        let reopened = ReminderPreferences(defaults: defaults)
        #expect(reopened.systemNotificationsEnabled)
        #expect(reopened.deliveryHour == 18)
    }

    @Test("A daily plan contains only a generic count and the next local delivery date")
    func genericPlan() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3_600)!
        let now = try #require(calendar.date(from: DateComponents(
            year: 2026, month: 7, day: 11, hour: 10
        )))

        let plan = try #require(ReminderNotificationPlan.make(
            reminderCount: 4,
            deliveryHour: 9,
            now: now,
            calendar: calendar
        ))

        #expect(plan.identifier == "com.wadesheng.Prism.reminder-summary")
        #expect(plan.title == "Prism 财务提醒")
        #expect(plan.body == "你有 4 项本地财务事项需要复核。打开 Prism 查看详情。")
        #expect(!plan.body.contains("资产"))
        #expect(!plan.body.contains("金额"))
        #expect(!plan.body.contains("季度配置复核"))
        #expect(!plan.body.contains("现金"))
        #expect(calendar.component(.day, from: plan.deliverAt) == 12)
        #expect(calendar.component(.hour, from: plan.deliverAt) == 9)
        #expect(ReminderNotificationPlan.make(
            reminderCount: 0,
            deliveryHour: 9,
            now: now,
            calendar: calendar
        ) == nil)
    }

    @Test("Permission is requested only by explicit enable and disabled delivery clears pending work")
    @MainActor
    func explicitPermissionBoundary() async throws {
        let suite = "prism-reminder-controller-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ReminderPreferences(defaults: defaults)
        let service = RecordingReminderNotificationService(
            authorization: .notRequested,
            grantsRequest: true
        )
        let controller = ReminderNotificationController(service: service)

        await controller.refreshAuthorization()
        #expect(await service.requestCount == 0)
        #expect(!preferences.systemNotificationsEnabled)

        await controller.enable(preferences: preferences)
        #expect(await service.requestCount == 1)
        #expect(preferences.systemNotificationsEnabled)
        #expect(controller.authorization == .authorized)

        await controller.synchronize(
            reminderCount: 3,
            preferences: preferences,
            now: Date(timeIntervalSince1970: 1_783_756_800)
        )
        #expect(await service.lastPlan?.body.contains("3 项") == true)

        await controller.disable(preferences: preferences)
        #expect(!preferences.systemNotificationsEnabled)
        #expect(await service.lastPlan == nil)
    }
}

private actor RecordingReminderNotificationService: ReminderNotificationManaging {
    private(set) var currentAuthorization: ReminderNotificationAuthorization
    private(set) var requestCount = 0
    private(set) var plans: [ReminderNotificationPlan?] = []
    private let grantsRequest: Bool
    var lastPlan: ReminderNotificationPlan? { plans.last ?? nil }

    init(
        authorization: ReminderNotificationAuthorization,
        grantsRequest: Bool
    ) {
        currentAuthorization = authorization
        self.grantsRequest = grantsRequest
    }

    func authorization() -> ReminderNotificationAuthorization {
        currentAuthorization
    }

    func requestAuthorization() -> Bool {
        requestCount += 1
        if grantsRequest { currentAuthorization = .authorized }
        return grantsRequest
    }

    func replaceSummary(with plan: ReminderNotificationPlan?) {
        plans.append(plan)
    }
}

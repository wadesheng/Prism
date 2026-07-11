import Foundation
import Observation
import UserNotifications

struct ReminderNotificationPlan: Equatable, Sendable {
    static let summaryIdentifier = "com.wadesheng.Prism.reminder-summary"

    let identifier: String
    let title: String
    let body: String
    let deliverAt: Date

    static func make(
        reminderCount: Int,
        deliveryHour: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> Self? {
        guard reminderCount > 0, (0...23).contains(deliveryHour) else { return nil }
        let calendar = calendar
        guard var delivery = calendar.date(
            bySettingHour: deliveryHour,
            minute: 0,
            second: 0,
            of: now
        ) else { return nil }
        if delivery <= now {
            guard let next = calendar.date(byAdding: .day, value: 1, to: delivery) else {
                return nil
            }
            delivery = next
        }
        return Self(
            identifier: summaryIdentifier,
            title: "Prism 财务提醒",
            body: "你有 \(reminderCount) 项本地财务事项需要复核。打开 Prism 查看详情。",
            deliverAt: delivery
        )
    }
}

enum ReminderNotificationAuthorization: String, Equatable, Sendable {
    case unknown
    case notRequested
    case denied
    case authorized
}

protocol ReminderNotificationManaging: Sendable {
    func authorization() async -> ReminderNotificationAuthorization
    func requestAuthorization() async throws -> Bool
    func replaceSummary(with plan: ReminderNotificationPlan?) async throws
}

struct SystemReminderNotificationService: ReminderNotificationManaging {
    func authorization() async -> ReminderNotificationAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notRequested
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .authorized
        @unknown default: return .unknown
        }
    }

    func requestAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .badge, .sound]
        )
    }

    func replaceSummary(with plan: ReminderNotificationPlan?) async throws {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(
            withIdentifiers: [ReminderNotificationPlan.summaryIdentifier]
        )
        guard let plan else { return }
        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = plan.body
        content.sound = .default
        var calendar = Calendar.current
        calendar.timeZone = .current
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: plan.deliverAt
        )
        let request = UNNotificationRequest(
            identifier: plan.identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(
                dateMatching: components,
                repeats: false
            )
        )
        try await center.add(request)
    }
}

@MainActor
@Observable
final class ReminderNotificationController {
    private(set) var authorization: ReminderNotificationAuthorization = .unknown
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    @ObservationIgnored private let service: any ReminderNotificationManaging

    init(service: any ReminderNotificationManaging = SystemReminderNotificationService()) {
        self.service = service
    }

    func refreshAuthorization() async {
        authorization = await service.authorization()
    }

    func enable(preferences: ReminderPreferences) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let granted: Bool
            let current = await service.authorization()
            if current == .authorized {
                granted = true
            } else if current == .notRequested {
                granted = try await service.requestAuthorization()
            } else {
                granted = false
            }
            authorization = await service.authorization()
            preferences.systemNotificationsEnabled = granted
            if !granted {
                errorMessage = authorization == .denied
                    ? "系统通知权限已被拒绝，可在“系统设置 → 通知 → Prism”中更改。"
                    : "未启用系统通知；应用内提醒仍可正常使用。"
            }
        } catch {
            preferences.systemNotificationsEnabled = false
            errorMessage = "无法请求系统通知权限；应用内提醒未受影响。"
            authorization = await service.authorization()
        }
    }

    func disable(preferences: ReminderPreferences) async {
        preferences.systemNotificationsEnabled = false
        do {
            try await service.replaceSummary(with: nil)
            errorMessage = nil
        } catch {
            errorMessage = "无法移除待发送通知，请检查系统通知设置。"
        }
        authorization = await service.authorization()
    }

    func synchronize(
        reminderCount: Int,
        preferences: ReminderPreferences,
        now: Date = Date()
    ) async {
        guard preferences.systemNotificationsEnabled else {
            try? await service.replaceSummary(with: nil)
            return
        }
        let current = await service.authorization()
        authorization = current
        guard current == .authorized else {
            preferences.systemNotificationsEnabled = false
            errorMessage = "系统通知权限不可用；已停止安排通知。应用内提醒仍可使用。"
            try? await service.replaceSummary(with: nil)
            return
        }
        do {
            let plan = ReminderNotificationPlan.make(
                reminderCount: reminderCount,
                deliveryHour: preferences.deliveryHour,
                now: now
            )
            try await service.replaceSummary(with: plan)
            errorMessage = nil
        } catch {
            errorMessage = "无法更新下一次提醒通知；应用内提醒仍可使用。"
        }
    }
}

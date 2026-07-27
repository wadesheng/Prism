import Foundation
import Observation

enum AdvisorDailyAutomationError: Error, Equatable, Sendable {
    case invalidSchedule
    case invalidAuthorization
    case invalidExecutionRecord
    case storageFailure
}

struct AdvisorAutomaticAuthorization: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let currentDisclosureVersion = AdvisorAnalysisInput.currentSchemaVersion
    static let currentPrivacyVersion = 1

    let schemaVersion: Int
    let providerID: String
    let disclosureVersion: Int
    let privacyVersion: Int
    let enabledAt: Date

    init(
        providerID: String,
        disclosureVersion: Int,
        privacyVersion: Int,
        enabledAt: Date
    ) throws {
        guard CloudAdvisorProviderID(rawValue: providerID) != nil,
              disclosureVersion > 0,
              privacyVersion > 0,
              BusinessDateValidator.isSupportedUTCInstant(enabledAt) else {
            throw AdvisorDailyAutomationError.invalidAuthorization
        }
        schemaVersion = Self.currentSchemaVersion
        self.providerID = providerID
        self.disclosureVersion = disclosureVersion
        self.privacyVersion = privacyVersion
        self.enabledAt = enabledAt
    }

    func isCurrent(
        providerID: String,
        disclosureVersion: Int,
        privacyVersion: Int
    ) -> Bool {
        schemaVersion == Self.currentSchemaVersion
            && self.providerID == providerID
            && self.disclosureVersion == disclosureVersion
            && self.privacyVersion == privacyVersion
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, providerID, disclosureVersion, privacyVersion, enabledAt
    }

    init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "daily.authorization"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(Int.self, forKey: .schemaVersion)
                == Self.currentSchemaVersion else {
            throw AdvisorDailyAutomationError.invalidAuthorization
        }
        try self.init(
            providerID: values.decode(String.self, forKey: .providerID),
            disclosureVersion: values.decode(Int.self, forKey: .disclosureVersion),
            privacyVersion: values.decode(Int.self, forKey: .privacyVersion),
            enabledAt: values.decode(Date.self, forKey: .enabledAt)
        )
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encode(providerID, forKey: .providerID)
        try values.encode(disclosureVersion, forKey: .disclosureVersion)
        try values.encode(privacyVersion, forKey: .privacyVersion)
        try values.encode(enabledAt, forKey: .enabledAt)
    }
}

enum AdvisorDailyScheduleDecision: Equatable, Sendable {
    case waiting
    case due
}

struct AdvisorDailySchedule: Codable, Equatable, Sendable {
    static let beijingTimeZone = TimeZone(identifier: "Asia/Shanghai")!
    static let `default` = try! AdvisorDailySchedule(hour: 8, minute: 0)

    let minuteOfDay: Int

    init(hour: Int, minute: Int) throws {
        guard (0...23).contains(hour), (0...59).contains(minute), minute.isMultiple(of: 15) else {
            throw AdvisorDailyAutomationError.invalidSchedule
        }
        minuteOfDay = hour * 60 + minute
    }

    var hour: Int { minuteOfDay / 60 }
    var minute: Int { minuteOfDay % 60 }

    func decision(at date: Date) -> AdvisorDailyScheduleDecision {
        let components = Self.calendar.dateComponents([.hour, .minute], from: date)
        let currentMinute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        return currentMinute >= minuteOfDay ? .due : .waiting
    }

    func beijingDay(at date: Date) -> String {
        Self.dayFormatter.string(from: date)
    }

    func nextDueDate(after date: Date) -> Date? {
        let start = Self.calendar.startOfDay(for: date)
        guard let today = Self.calendar.date(
            byAdding: .minute,
            value: minuteOfDay,
            to: start
        ) else { return nil }
        if today > date { return today }
        return Self.calendar.date(byAdding: .day, value: 1, to: today)
    }

    func beijingDayInterval(containing date: Date) -> DateInterval? {
        let start = Self.calendar.startOfDay(for: date)
        guard let end = Self.calendar.date(byAdding: .day, value: 1, to: start) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = beijingTimeZone
        return value
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = beijingTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

@MainActor
@Observable
final class AdvisorDailyAnalysisPreferences {
    enum StorageKey {
        static let authorization = "advisor.daily.authorization"
        static let scheduleMinuteOfDay = "advisor.daily.scheduleMinuteOfDay"
    }

    private(set) var authorization: AdvisorAutomaticAuthorization?
    private(set) var schedule: AdvisorDailySchedule

    var isEnabled: Bool { authorization != nil }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var providerID: String?
    @ObservationIgnored private let requiredDisclosureVersion: Int
    @ObservationIgnored private let requiredPrivacyVersion: Int

    init(
        defaults: UserDefaults = .standard,
        providerID: String? = OpenAIAdvisorConfiguration.providerID,
        requiredDisclosureVersion: Int = AdvisorAutomaticAuthorization.currentDisclosureVersion,
        requiredPrivacyVersion: Int = AdvisorAutomaticAuthorization.currentPrivacyVersion
    ) {
        self.defaults = defaults
        self.providerID = providerID
        self.requiredDisclosureVersion = requiredDisclosureVersion
        self.requiredPrivacyVersion = requiredPrivacyVersion

        if let raw = defaults.object(forKey: StorageKey.scheduleMinuteOfDay) as? NSNumber,
           (0..<1_440).contains(raw.intValue), raw.intValue.isMultiple(of: 15),
           let restored = try? AdvisorDailySchedule(
                hour: raw.intValue / 60,
                minute: raw.intValue % 60
           ) {
            schedule = restored
        } else {
            schedule = .default
            defaults.set(schedule.minuteOfDay, forKey: StorageKey.scheduleMinuteOfDay)
        }

        if let data = defaults.data(forKey: StorageKey.authorization),
           let restored = try? Self.decoder.decode(
                AdvisorAutomaticAuthorization.self,
                from: data
           ),
           let providerID,
           restored.isCurrent(
                providerID: providerID,
                disclosureVersion: requiredDisclosureVersion,
                privacyVersion: requiredPrivacyVersion
           ) {
            authorization = restored
        } else {
            authorization = nil
            defaults.removeObject(forKey: StorageKey.authorization)
        }
    }

    func enable(
        providerID: String,
        disclosureVersion: Int,
        privacyVersion: Int,
        enabledAt: Date
    ) throws {
        let value = try AdvisorAutomaticAuthorization(
            providerID: providerID,
            disclosureVersion: disclosureVersion,
            privacyVersion: privacyVersion,
            enabledAt: enabledAt
        )
        guard let requiredProviderID = self.providerID,
              value.isCurrent(
            providerID: requiredProviderID,
            disclosureVersion: requiredDisclosureVersion,
            privacyVersion: requiredPrivacyVersion
        ) else { throw AdvisorDailyAutomationError.invalidAuthorization }
        do {
            defaults.set(try Self.encoder.encode(value), forKey: StorageKey.authorization)
            authorization = value
        } catch {
            throw AdvisorDailyAutomationError.storageFailure
        }
    }

    func disable() {
        authorization = nil
        defaults.removeObject(forKey: StorageKey.authorization)
    }

    func updateRequiredProvider(_ providerID: String?) {
        self.providerID = providerID
        guard let authorization else { return }
        guard let providerID,
              authorization.isCurrent(
                providerID: providerID,
                disclosureVersion: requiredDisclosureVersion,
                privacyVersion: requiredPrivacyVersion
              ) else {
            disable()
            return
        }
    }

    func setSchedule(hour: Int, minute: Int) throws {
        let value = try AdvisorDailySchedule(hour: hour, minute: minute)
        schedule = value
        defaults.set(value.minuteOfDay, forKey: StorageKey.scheduleMinuteOfDay)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

enum AdvisorDailyExecutionStatus: String, Codable, Equatable, Sendable {
    case waiting
    case running
    case completed
    case skipped
    case failed
}

enum AdvisorDailyExecutionErrorCode: String, Codable, Equatable, Sendable {
    case providerUnavailable
    case authorizationUnavailable
    case credentialUnavailable
    case cancelled
    case invalidResponse
    case storageUnavailable
    case interrupted
    case manualReportCompleted
}

struct AdvisorDailyExecutionRecord: Codable, Equatable, Sendable {
    let beijingDay: String
    let status: AdvisorDailyExecutionStatus
    let attemptedAt: Date?
    let origin: AdvisorReportOrigin?
    let inputDigest: String?
    let errorCode: AdvisorDailyExecutionErrorCode?

    init(
        beijingDay: String,
        status: AdvisorDailyExecutionStatus,
        attemptedAt: Date?,
        origin: AdvisorReportOrigin?,
        inputDigest: String?,
        errorCode: AdvisorDailyExecutionErrorCode?
    ) throws {
        guard Self.isValidDay(beijingDay),
              attemptedAt.map(BusinessDateValidator.isSupportedUTCInstant) ?? true,
              inputDigest == nil || AdvisorReportValidation.isSHA256(inputDigest!),
              (status == .waiting || attemptedAt != nil),
              (status == .waiting || origin != nil) else {
            throw AdvisorDailyAutomationError.invalidExecutionRecord
        }
        self.beijingDay = beijingDay
        self.status = status
        self.attemptedAt = attemptedAt
        self.origin = origin
        self.inputDigest = inputDigest
        self.errorCode = errorCode
    }

    private static func isValidDay(_ value: String) -> Bool {
        guard value.count == 10 else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = AdvisorDailySchedule.beijingTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: value).map { formatter.string(from: $0) == value } ?? false
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case beijingDay, status, attemptedAt, origin, inputDigest, errorCode
    }

    init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "daily.execution"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            beijingDay: values.decode(String.self, forKey: .beijingDay),
            status: values.decode(AdvisorDailyExecutionStatus.self, forKey: .status),
            attemptedAt: values.decodeIfPresent(Date.self, forKey: .attemptedAt),
            origin: values.decodeIfPresent(AdvisorReportOrigin.self, forKey: .origin),
            inputDigest: values.decodeIfPresent(String.self, forKey: .inputDigest),
            errorCode: values.decodeIfPresent(
                AdvisorDailyExecutionErrorCode.self,
                forKey: .errorCode
            )
        )
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(beijingDay, forKey: .beijingDay)
        try values.encode(status, forKey: .status)
        try values.encode(attemptedAt, forKey: .attemptedAt)
        try values.encode(origin, forKey: .origin)
        try values.encode(inputDigest, forKey: .inputDigest)
        try values.encode(errorCode, forKey: .errorCode)
    }
}

@MainActor
final class AdvisorDailyExecutionJournal {
    enum StorageKey {
        static let records = "advisor.daily.executionJournal"
    }

    private(set) var records: [AdvisorDailyExecutionRecord]
    private let defaults: UserDefaults
    private let clock: any AppClock
    private let persistRecords: (Data) throws -> Void

    init(
        defaults: UserDefaults = .standard,
        clock: any AppClock = SystemAppClock(),
        persistRecords: ((Data) throws -> Void)? = nil
    ) {
        self.defaults = defaults
        self.clock = clock
        self.persistRecords = persistRecords ?? { data in
            defaults.set(data, forKey: StorageKey.records)
        }
        if let data = defaults.data(forKey: StorageKey.records),
           let restored = try? Self.decoder.decode(
                [AdvisorDailyExecutionRecord].self,
                from: data
           ) {
            records = Self.normalized(restored, referenceDate: clock.now())
            if records != restored, let normalized = try? Self.encoder.encode(records) {
                try? self.persistRecords(normalized)
            }
        } else {
            records = []
            defaults.removeObject(forKey: StorageKey.records)
        }
        repairInterruptedExecution()
    }

    func record(for beijingDay: String) -> AdvisorDailyExecutionRecord? {
        records.first { $0.beijingDay == beijingDay }
    }

    func save(_ record: AdvisorDailyExecutionRecord) throws {
        var updated = records
        updated.removeAll { $0.beijingDay == record.beijingDay }
        updated.append(record)
        let referenceDate = max(clock.now(), record.attemptedAt ?? clock.now())
        updated = Self.normalized(updated, referenceDate: referenceDate)
        do {
            try persistRecords(Self.encoder.encode(updated))
            records = updated
        }
        catch { throw AdvisorDailyAutomationError.storageFailure }
    }

    func clear() {
        records = []
        defaults.removeObject(forKey: StorageKey.records)
    }

    private func repairInterruptedExecution() {
        var changed = false
        records = records.map { record in
            guard record.status == .running else { return record }
            changed = true
            return (try? AdvisorDailyExecutionRecord(
                beijingDay: record.beijingDay,
                status: .failed,
                attemptedAt: record.attemptedAt,
                origin: record.origin,
                inputDigest: record.inputDigest,
                errorCode: .interrupted
            )) ?? record
        }
        if changed, let data = try? Self.encoder.encode(records) {
            try? persistRecords(data)
        }
    }

    private static func normalized(
        _ values: [AdvisorDailyExecutionRecord],
        referenceDate: Date
    ) -> [AdvisorDailyExecutionRecord] {
        var byDay: [String: AdvisorDailyExecutionRecord] = [:]
        for value in values { byDay[value.beijingDay] = value }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AdvisorDailySchedule.beijingTimeZone
        let referenceDay = calendar.startOfDay(for: referenceDate)
        let earliest = calendar.date(byAdding: .day, value: -29, to: referenceDay)!
        return byDay.values.filter { value in
            guard let date = dayFormatter.date(from: value.beijingDay) else { return false }
            return date >= earliest && date <= referenceDay
        }.sorted { $0.beijingDay < $1.beijingDay }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = AdvisorDailySchedule.beijingTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

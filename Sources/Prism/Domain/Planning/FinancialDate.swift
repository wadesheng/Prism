import Foundation

public enum FinancialDateError: Error, Equatable, Sendable {
    case yearOutOfRange(Int)
    case invalidDate(year: Int, month: Int, day: Int)
}

public struct FinancialDate: Codable, Hashable, Sendable {
    public static let supportedYearRange = 1900...2200

    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) throws {
        guard Self.supportedYearRange.contains(year) else {
            throw FinancialDateError.yearOutOfRange(year)
        }
        guard BusinessDateValidator.startOfDay(
            year: year,
            month: month,
            day: day,
            calendar: BusinessDateValidator.utcGregorianCalendar()
        ) != nil else {
            throw FinancialDateError.invalidDate(year: year, month: month, day: day)
        }

        self.year = year
        self.month = month
        self.day = day
    }

    public static func businessDate(
        from instant: Date,
        timeZone: TimeZone
    ) -> FinancialDate? {
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let components =
                BusinessDateValidator
                    .supportedComponents(
                        for: instant,
                        calendar: calendar
                    ) else {
            return nil
        }
        return try? FinancialDate(
            year: components.year,
            month: components.month,
            day: components.day
        )
    }

    private enum CodingKeys: String, CodingKey {
        case year
        case month
        case day
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            year: container.decode(Int.self, forKey: .year),
            month: container.decode(Int.self, forKey: .month),
            day: container.decode(Int.self, forKey: .day)
        )
    }
}

enum BusinessDateValidator {
    struct Components {
        let year: Int
        let month: Int
        let day: Int
    }

    static func utcGregorianCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    static func supportedComponents(for date: Date, calendar: Calendar) -> Components? {
        guard date.timeIntervalSinceReferenceDate.isFinite else {
            return nil
        }

        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year,
              let month = components.month,
              let day = components.day,
              FinancialDate.supportedYearRange.contains(year),
              startOfDay(year: year, month: month, day: day, calendar: calendar) != nil else {
            return nil
        }
        return Components(year: year, month: month, day: day)
    }

    static func isSupportedUTCInstant(_ date: Date) -> Bool {
        supportedComponents(for: date, calendar: utcGregorianCalendar()) != nil
    }

    static func startOfDay(
        year: Int,
        month: Int,
        day: Int,
        calendar: Calendar
    ) -> Date? {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day

        guard let representedDate = calendar.date(from: components),
              representedDate.timeIntervalSinceReferenceDate.isFinite else {
            return nil
        }
        let representedComponents = calendar.dateComponents([.year, .month, .day], from: representedDate)
        guard representedComponents.year == year,
              representedComponents.month == month,
              representedComponents.day == day else {
            return nil
        }
        return calendar.startOfDay(for: representedDate)
    }
}

import Foundation

/// A travel date stored as a normalized calendar day — year/month/day with NO time of day
/// (R2.7). Keeping the components (rather than a `Date`) avoids the timezone off-by-one that
/// bites date-range filtering (Phase 3): the day you tapped is the day that is stored.
public struct CalendarDay: Hashable, Comparable, Codable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The calendar day that `date` falls on, in the given calendar (defaults to current).
    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1, month: c.month ?? 1, day: c.day ?? 1)
    }

    public static func today(_ calendar: Calendar = .current, now: Date = Date()) -> CalendarDay {
        CalendarDay(now, calendar: calendar)
    }

    /// Midnight at the start of this calendar day, for display/formatting.
    public func startOfDay(in calendar: Calendar = .current) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    public static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

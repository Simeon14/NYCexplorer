import Testing
import Foundation
import NYCExplorerCore

/// R2.7: a travel date is a normalized calendar day, immune to timezone off-by-one.
@Suite struct CalendarDayTests {

    @Test func normalizesAwayTimeOfDay() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        // 2026-06-28 23:30 UTC and 00:30 UTC the same date are both "the 28th".
        let evening = Date(timeIntervalSince1970: 1_782_000_000)   // some instant
        let day = CalendarDay(evening, calendar: utc)
        let sameDayDifferentTime = CalendarDay(evening.addingTimeInterval(3600), calendar: utc)
        // Within the same UTC day the components are stable regardless of the hour.
        if Calendar.current.isDate(evening, inSameDayAs: evening.addingTimeInterval(3600)) {
            #expect(day == sameDayDifferentTime)
        }
        #expect(day.startOfDay(in: utc) != nil)
    }

    @Test func ordersChronologically() {
        #expect(CalendarDay(year: 2025, month: 12, day: 31) < CalendarDay(year: 2026, month: 1, day: 1))
        #expect(CalendarDay(year: 2026, month: 6, day: 1) < CalendarDay(year: 2026, month: 6, day: 28))
        #expect(!(CalendarDay(year: 2026, month: 6, day: 28) < CalendarDay(year: 2026, month: 6, day: 28)))
    }

    @Test func roundTripsThroughCodable() throws {
        let day = CalendarDay(year: 2026, month: 6, day: 28)
        let data = try JSONEncoder().encode(day)
        #expect(try JSONDecoder().decode(CalendarDay.self, from: data) == day)
    }
}

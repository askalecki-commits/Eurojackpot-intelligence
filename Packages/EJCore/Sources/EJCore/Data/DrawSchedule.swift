import Foundation

/// Harmonogram losowań. Godziny wg czasu helsińskiego (Wikipedia, 2026-12-10):
/// wtorek 21:15, piątek 21:00 (odpowiednio 20:15 i 20:00 czasu polskiego).
public enum DrawSchedule {
    public static let timeZone = TimeZone(identifier: "Europe/Helsinki")!

    /// Data i godzina najbliższego losowania po `now` (wg aktualnych zasad).
    public static func nextDraw(after now: Date = Date(), rules: RuleSet = RuleBook.current) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let startOfToday = cal.startOfDay(for: now)
        for offset in 0..<15 {
            guard let day = cal.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
            let wd = cal.component(.weekday, from: day)
            guard rules.drawWeekdays.contains(wd) else { continue }
            let (h, m) = wd == 3 ? (21, 15) : (21, 0)
            if let t = cal.date(bySettingHour: h, minute: m, second: 0, of: day), t > now { return t }
        }
        return now
    }

    /// Godzina, po której wyniki danego dnia zwykle są już opublikowane (ok. 2 h po losowaniu).
    public static func resultsExpected(for day: DrawDay) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let base = cal.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 23, minute: 30))!
        return base
    }
}

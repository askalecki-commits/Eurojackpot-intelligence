import Foundation

/// Dzień kalendarzowy losowania w formacie ISO `yyyy-MM-dd` (bez strefy czasowej).
/// Porównywanie leksykograficzne jest równoważne chronologicznemu.
public struct DrawDay: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let iso: String
    public let year: Int
    public let month: Int
    public let day: Int

    public init?(_ iso: String) {
        let trimmed = iso.trimmingCharacters(in: .whitespaces)
        let datePart = String(trimmed.prefix(10))
        let parts = datePart.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              parts[0].count == 4, (1...12).contains(m), (1...31).contains(d) else { return nil }
        guard DrawDay.isValid(year: y, month: m, day: d) else { return nil }
        self.year = y; self.month = m; self.day = d
        self.iso = String(format: "%04d-%02d-%02d", y, m, d)
    }

    public init(year: Int, month: Int, day: Int) {
        self.year = year; self.month = month; self.day = day
        self.iso = String(format: "%04d-%02d-%02d", year, month, day)
    }

    public init(date: Date, timeZone: TimeZone = TimeZone(identifier: "Europe/Berlin")!) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    private static func isValid(year: Int, month: Int, day: Int) -> Bool {
        let dim = [31, (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= dim[month - 1]
    }

    public static func < (lhs: DrawDay, rhs: DrawDay) -> Bool { lhs.iso < rhs.iso }

    // Kodowane jako pojedynczy łańcuch "yyyy-MM-dd".
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let d = DrawDay(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Niepoprawna data: \(s)")
        }
        self = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(iso)
    }

    public static func == (lhs: DrawDay, rhs: DrawDay) -> Bool { lhs.iso == rhs.iso }
    public func hash(into hasher: inout Hasher) { hasher.combine(iso) }

    public var description: String { iso }

    /// Kalendarz gregoriański w UTC – wystarczający do arytmetyki na dniach.
    static var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    /// Północ UTC danego dnia.
    public var date: Date {
        DrawDay.utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// 1 = niedziela … 7 = sobota.
    public var weekday: Int {
        DrawDay.utcCalendar.component(.weekday, from: date)
    }

    public func adding(days: Int) -> DrawDay {
        let d = DrawDay.utcCalendar.date(byAdding: .day, value: days, to: date)!
        return DrawDay(date: d, timeZone: TimeZone(identifier: "UTC")!)
    }

    public func days(to other: DrawDay) -> Int {
        DrawDay.utcCalendar.dateComponents([.day], from: date, to: other.date).day ?? 0
    }
}

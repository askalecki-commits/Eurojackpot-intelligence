import Foundation

public struct BetEntry: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var date: Date
    public var drawDay: DrawDay?
    public var lines: Int
    public var costPerLine: Double
    public var note: String
    public var totalCost: Double { Double(lines) * costPerLine }

    public init(id: UUID = UUID(), date: Date, drawDay: DrawDay? = nil, lines: Int, costPerLine: Double, note: String = "") {
        self.id = id; self.date = date; self.drawDay = drawDay; self.lines = lines; self.costPerLine = costPerLine; self.note = note
    }
}

public struct WinEntry: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var date: Date
    public var amount: Double
    public var tier: Int?
    public var note: String

    public init(id: UUID = UUID(), date: Date, amount: Double, tier: Int? = nil, note: String = "") {
        self.id = id; self.date = date; self.amount = amount; self.tier = tier; self.note = note
    }
}

public struct PeriodSummary: Codable, Hashable, Identifiable, Sendable {
    public var id: String { label }
    public let label: String
    public let start: Date
    public let spent: Double
    public let won: Double
    public var balance: Double { won - spent }
}

public struct BudgetSummary: Sendable {
    public let totalSpent: Double
    public let totalWon: Double
    public let balance: Double
    /// ROI = (wygrane − wydatki) / wydatki; nil przy braku wydatków.
    public let roi: Double?
    public let spentThisWeek: Double
    public let spentThisMonth: Double
    public let spentThisYear: Double
    public let monthlyLimit: Double?
    public let limitUsed: Double?
    public let limitExceeded: Bool
    public let monthly: [PeriodSummary]
    /// Neutralny komunikat (bez zachęt do gry).
    public let message: String
}

/// Kontrola wydatków. Moduł nie zachęca do gry: brak sugestii „odrabiania strat”, komunikaty neutralne,
/// przekroczenie limitu jest wyraźnie sygnalizowane.
public enum BudgetCalculator {
    public static let defaultCostPerLinePLN = 12.5

    public static func summarize(bets: [BetEntry], wins: [WinEntry], monthlyLimit: Double?, now: Date = Date(),
                                 calendar: Calendar = Calendar(identifier: .gregorian)) -> BudgetSummary {
        var cal = calendar
        cal.firstWeekday = 2 // poniedziałek
        let spent = bets.reduce(0) { $0 + $1.totalCost }
        let won = wins.reduce(0) { $0 + $1.amount }
        func spentIn(_ comp: Calendar.Component) -> Double {
            guard let interval = cal.dateInterval(of: comp, for: now) else { return 0 }
            return bets.filter { interval.contains($0.date) }.reduce(0) { $0 + $1.totalCost }
        }
        let month = spentIn(.month)
        var monthly: [PeriodSummary] = []
        let allDates = bets.map(\.date) + wins.map(\.date)
        if let first = allDates.min(), var cursor = cal.dateInterval(of: .month, for: first)?.start {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM"
            fmt.calendar = cal
            while cursor <= now {
                guard let next = cal.date(byAdding: .month, value: 1, to: cursor) else { break }
                let range = cursor..<next
                monthly.append(PeriodSummary(label: fmt.string(from: cursor), start: cursor,
                                             spent: bets.filter { range.contains($0.date) }.reduce(0) { $0 + $1.totalCost },
                                             won: wins.filter { range.contains($0.date) }.reduce(0) { $0 + $1.amount }))
                cursor = next
            }
        }
        let used = monthlyLimit.map { $0 > 0 ? month / $0 : 0 }
        let exceeded = (monthlyLimit ?? .infinity) < month
        let msg: String
        if exceeded {
            msg = "Przekroczono miesięczny limit wydatków. Rozważ przerwę w grze do końca miesiąca."
        } else if let u = used, u >= 0.8 {
            msg = "Wykorzystano \(Int(u * 100))% miesięcznego limitu."
        } else {
            msg = "Gra losowa ma ujemną wartość oczekiwaną – traktuj wydatki jako koszt rozrywki, nie inwestycję."
        }
        return BudgetSummary(totalSpent: spent, totalWon: won, balance: won - spent, roi: spent > 0 ? (won - spent) / spent : nil,
                             spentThisWeek: spentIn(.weekOfYear), spentThisMonth: month, spentThisYear: spentIn(.year),
                             monthlyLimit: monthlyLimit, limitUsed: used, limitExceeded: exceeded, monthly: monthly, message: msg)
    }
}

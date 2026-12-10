import Foundation

/// Zasady gry obowiązujące w danym okresie.
///
/// Historia (źródło: Wikipedia „Eurojackpot”, zweryfikowane 2026-12-10):
/// - era 1: 2012-03-23 … 2014-10-09 – 5 z 50 + 2 z 8, losowania w piątki,
/// - era 2: 2014-10-10 … 2022-03-24 – 5 z 50 + 2 z 10, losowania w piątki,
/// - era 3: od 2022-03-25 – 5 z 50 + 2 z 12, losowania we wtorki i piątki.
public struct RuleSet: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let validFrom: DrawDay
    public let validTo: DrawDay?
    public let mainCount: Int
    public let mainMax: Int
    public let euroCount: Int
    public let euroMax: Int
    /// Dni tygodnia losowań wg kalendarza gregoriańskiego (1 = niedziela … 7 = sobota).
    public let drawWeekdays: Set<Int>

    public init(id: String, validFrom: DrawDay, validTo: DrawDay?, mainCount: Int = 5, mainMax: Int = 50,
                euroCount: Int = 2, euroMax: Int, drawWeekdays: Set<Int>) {
        self.id = id
        self.validFrom = validFrom
        self.validTo = validTo
        self.mainCount = mainCount
        self.mainMax = mainMax
        self.euroCount = euroCount
        self.euroMax = euroMax
        self.drawWeekdays = drawWeekdays
    }

    public func contains(_ day: DrawDay) -> Bool {
        if day < validFrom { return false }
        if let to = validTo, day > to { return false }
        return true
    }

    /// Liczba wszystkich możliwych kombinacji = odwrotność prawdopodobieństwa głównej wygranej.
    public var combinations: Double {
        Combinatorics.choose(mainMax, mainCount) * Combinatorics.choose(euroMax, euroCount)
    }

    public var jackpotProbability: Double { 1.0 / combinations }

    public var displayName: String { "5/\(mainMax) + 2/\(euroMax)" }
}

public enum RuleBook {
    public static let era1 = RuleSet(id: "EJ-2012", validFrom: DrawDay("2012-03-23")!, validTo: DrawDay("2014-10-09")!,
                                     euroMax: 8, drawWeekdays: [6])
    public static let era2 = RuleSet(id: "EJ-2014", validFrom: DrawDay("2014-10-10")!, validTo: DrawDay("2022-03-24")!,
                                     euroMax: 10, drawWeekdays: [6])
    public static let era3 = RuleSet(id: "EJ-2022", validFrom: DrawDay("2022-03-25")!, validTo: nil,
                                     euroMax: 12, drawWeekdays: [3, 6])

    public static let all: [RuleSet] = [era1, era2, era3]
    public static var current: RuleSet { era3 }
    public static let firstDrawDay = DrawDay("2012-03-23")!

    public static func rules(for day: DrawDay) -> RuleSet? {
        all.first { $0.contains(day) }
    }

    public static func rules(id: String) -> RuleSet? {
        all.first { $0.id == id }
    }
}

import Foundation

/// Statystyka częstotliwości jednej liczby.
public struct NumberFrequency: Codable, Hashable, Identifiable, Sendable {
    public var id: Int { number }
    public let number: Int
    public let count: Int
    public let expected: Double
    /// Odchylenie standardowe liczby wystąpień przy hipotezie losowości (rozkład dwumianowy).
    public let expectedSD: Double
    /// (count − expected) / SD.
    public let zScore: Double
    /// Obserwowana częstość wystąpienia na losowanie i jej 95% przedział Wilsona.
    public let rate: Double
    public let rateCI: ConfidenceInterval
    public let theoreticalRate: Double
}

public struct FrequencyReport: Codable, Sendable {
    public enum Pool: String, Codable, Sendable { case main, euro }
    public let pool: Pool
    public let ruleSetId: String?
    public let drawCount: Int
    public let windowLabel: String
    public let numbers: [NumberFrequency]
    public let chiSquare: Double
    public let degreesOfFreedom: Int
    public let pValue: Double

    public var mostFrequent: [NumberFrequency] { numbers.sorted { ($0.count, -$0.number) > ($1.count, -$1.number) } }
    public var leastFrequent: [NumberFrequency] { numbers.sorted { ($0.count, $0.number) < ($1.count, $1.number) } }
}

public enum FrequencyAnalysis {
    /// Okna analizy zgodne ze specyfikacją; `nil` = cała historia.
    public static let standardWindows: [Int?] = [10, 25, 50, 100, 250, 500, nil]

    /// Analiza liczb głównych (zasady 5/50 są niezmienne od 2012 – cała historia jest porównywalna).
    public static func main(_ draws: [Draw], lastN: Int? = nil) -> FrequencyReport {
        let sorted = draws.sorted { $0.day < $1.day }
        let window = lastN.map { Array(sorted.suffix($0)) } ?? sorted
        return analyze(window.map(\.main), poolSize: 50, picks: 5, pool: .main, ruleSetId: nil,
                       label: lastN.map { "ostatnie \($0)" } ?? "cała historia")
    }

    /// Analiza liczb dodatkowych – WYŁĄCZNIE w obrębie jednego okresu zasad (8/10/12),
    /// ponieważ teoretyczne prawdopodobieństwa różnią się między okresami.
    public static func euro(_ draws: [Draw], ruleSet: RuleSet = RuleBook.current, lastN: Int? = nil) -> FrequencyReport {
        let era = draws.filter { $0.ruleSetId == ruleSet.id }.sorted { $0.day < $1.day }
        let window = lastN.map { Array(era.suffix($0)) } ?? era
        return analyze(window.map(\.euro), poolSize: ruleSet.euroMax, picks: ruleSet.euroCount, pool: .euro,
                       ruleSetId: ruleSet.id, label: (lastN.map { "ostatnie \($0)" } ?? "cały okres") + " (\(ruleSet.displayName))")
    }

    public static func analyze(_ sets: [[Int]], poolSize: Int, picks: Int, pool: FrequencyReport.Pool,
                               ruleSetId: String?, label: String) -> FrequencyReport {
        var counts = [Int](repeating: 0, count: poolSize + 1)
        for s in sets { for n in s where n >= 1 && n <= poolSize { counts[n] += 1 } }
        let n = sets.count
        let p = Double(picks) / Double(poolSize)
        let expected = Double(n) * p
        let sd = (Double(n) * p * (1 - p)).squareRoot()
        var chi = 0.0
        var nums: [NumberFrequency] = []
        for k in 1...poolSize {
            let c = counts[k]
            if expected > 0 { chi += pow(Double(c) - expected, 2) / expected }
            nums.append(NumberFrequency(number: k, count: c, expected: expected, expectedSD: sd,
                                        zScore: sd > 0 ? (Double(c) - expected) / sd : 0,
                                        rate: n > 0 ? Double(c) / Double(n) : 0,
                                        rateCI: Descriptive.wilson(successes: c, trials: n),
                                        theoreticalRate: p))
        }
        // Przy losowaniu bez zwracania suma liczności jest stała, a liczności są ujemnie skorelowane.
        // Klasyczna statystyka chi² (df = K − 1) jest wtedy konserwatywna; korekta (K−1)/(K−k)
        // przywraca właściwy rozkład asymptotyczny.
        let df = poolSize - 1
        let correction = Double(poolSize - 1) / Double(poolSize - picks)
        let chiAdj = chi * correction
        let pv = n > 0 ? SpecialFunctions.chiSquareSF(chiAdj, df: Double(df)) : 1
        return FrequencyReport(pool: pool, ruleSetId: ruleSetId, drawCount: n, windowLabel: label, numbers: nums,
                               chiSquare: chiAdj, degreesOfFreedom: df, pValue: pv)
    }
}

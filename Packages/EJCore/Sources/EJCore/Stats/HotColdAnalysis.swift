import Foundation

public struct HotColdEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: Int { number }
    public let number: Int
    public let recentCount: Int
    public let recentExpected: Double
    public let recentZ: Double
    /// Liczba losowań od ostatniego wystąpienia (0 = wystąpiła w ostatnim losowaniu; nil = nigdy).
    public let drawsSinceLastSeen: Int?
    /// Najdłuższa przerwa w historii.
    public let longestGap: Int
    /// Średni odstęp między wystąpieniami (teoretycznie 1/p = 10 dla liczb głównych).
    public let meanGap: Double?
    /// Zmiana częstości: częstość w oknie minus częstość w całej historii.
    public let rateChange: Double
}

public struct HotColdReport: Codable, Sendable {
    public let window: Int
    public let entries: [HotColdEntry]
    /// Wartość p testu chi² jednorodności w oknie – zwykle wysoka: „gorące” liczby są szumem.
    public let windowPValue: Double
    public let disclaimer: String

    public var hot: [HotColdEntry] { entries.sorted { ($0.recentZ, -Double($0.number)) > ($1.recentZ, -Double($1.number)) } }
    public var cold: [HotColdEntry] { entries.sorted { ($0.recentZ, Double($0.number)) < ($1.recentZ, Double($1.number)) } }
    public var overdue: [HotColdEntry] { entries.sorted { ($0.drawsSinceLastSeen ?? Int.max) > ($1.drawsSinceLastSeen ?? Int.max) } }
}

public enum HotColdAnalysis {
    public static let gamblerFallacyNote =
        "Długa nieobecność liczby NIE zwiększa prawdopodobieństwa jej wylosowania – losowania są niezależne. " +
        "Ranking „gorących” i „zimnych” liczb opisuje przeszłość, a nie przyszłość."

    public static func mainNumbers(_ draws: [Draw], window: Int = 25) -> HotColdReport {
        let sorted = draws.sorted { $0.day < $1.day }
        return analyze(sorted.map(\.main), poolSize: 50, picks: 5, window: window)
    }

    public static func euroNumbers(_ draws: [Draw], ruleSet: RuleSet = RuleBook.current, window: Int = 25) -> HotColdReport {
        let era = draws.filter { $0.ruleSetId == ruleSet.id }.sorted { $0.day < $1.day }
        return analyze(era.map(\.euro), poolSize: ruleSet.euroMax, picks: ruleSet.euroCount, window: window)
    }

    public static func analyze(_ sets: [[Int]], poolSize: Int, picks: Int, window: Int) -> HotColdReport {
        let n = sets.count
        let w = min(window, n)
        let recent = sets.suffix(w)
        let p = Double(picks) / Double(poolSize)
        let expR = Double(w) * p
        let sdR = (Double(w) * p * (1 - p)).squareRoot()
        var entries: [HotColdEntry] = []
        var recentCounts = [Int](repeating: 0, count: poolSize + 1)
        for s in recent { for x in s where x <= poolSize { recentCounts[x] += 1 } }
        var totalCounts = [Int](repeating: 0, count: poolSize + 1)
        var lastIdx = [Int?](repeating: nil, count: poolSize + 1)
        var gaps = [[Int]](repeating: [], count: poolSize + 1)
        for (i, s) in sets.enumerated() {
            for x in s where x <= poolSize {
                totalCounts[x] += 1
                if let li = lastIdx[x] { gaps[x].append(i - li) }
                lastIdx[x] = i
            }
        }
        for k in 1...poolSize {
            let since = lastIdx[k].map { n - 1 - $0 }
            let longest = max(gaps[k].max() ?? 0, since ?? n)
            let meanGap = gaps[k].isEmpty ? nil : Double(gaps[k].reduce(0, +)) / Double(gaps[k].count)
            let totalRate = n > 0 ? Double(totalCounts[k]) / Double(n) : 0
            let recentRate = w > 0 ? Double(recentCounts[k]) / Double(w) : 0
            entries.append(HotColdEntry(number: k, recentCount: recentCounts[k], recentExpected: expR,
                                        recentZ: sdR > 0 ? (Double(recentCounts[k]) - expR) / sdR : 0,
                                        drawsSinceLastSeen: since, longestGap: longest, meanGap: meanGap,
                                        rateChange: recentRate - totalRate))
        }
        let fr = FrequencyAnalysis.analyze(Array(recent), poolSize: poolSize, picks: picks, pool: .main, ruleSetId: nil, label: "")
        return HotColdReport(window: w, entries: entries, windowPValue: fr.pValue, disclaimer: gamblerFallacyNote)
    }
}

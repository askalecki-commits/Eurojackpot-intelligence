import Foundation

/// Porównanie rozkładu empirycznego z teoretycznym (test zgodności chi²).
public struct DistributionComparison: Codable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let categories: [String]
    public let observed: [Int]
    public let expectedProbabilities: [Double]
    public let chiSquare: Double
    public let degreesOfFreedom: Int
    public let pValue: Double

    public var total: Int { observed.reduce(0, +) }
    public var expectedCounts: [Double] { expectedProbabilities.map { $0 * Double(total) } }
}

public enum GoodnessOfFit {
    /// Test chi² z łączeniem sąsiednich kategorii o liczności oczekiwanej < 5.
    public static func test(name: String, categories: [String], observed: [Int], probabilities: [Double]) -> DistributionComparison {
        let n = Double(observed.reduce(0, +))
        var obs: [Double] = []
        var exp: [Double] = []
        var accO = 0.0, accE = 0.0
        for i in observed.indices {
            accO += Double(observed[i]); accE += probabilities[i] * n
            if accE >= 5 { obs.append(accO); exp.append(accE); accO = 0; accE = 0 }
        }
        if accE > 0 || accO > 0 {
            if exp.isEmpty { obs.append(accO); exp.append(accE) }
            else { obs[obs.count - 1] += accO; exp[exp.count - 1] += accE }
        }
        var chi = 0.0
        for i in obs.indices where exp[i] > 0 { chi += pow(obs[i] - exp[i], 2) / exp[i] }
        let df = max(1, obs.count - 1)
        let p = n > 0 && obs.count > 1 ? SpecialFunctions.chiSquareSF(chi, df: Double(df)) : 1
        return DistributionComparison(name: name, categories: categories, observed: observed,
                                      expectedProbabilities: probabilities, chiSquare: chi, degreesOfFreedom: df, pValue: p)
    }
}

public struct StructureReport: Codable, Sendable {
    public let drawCount: Int
    public let evenOdd: DistributionComparison
    public let lowHigh: DistributionComparison
    public let sumBuckets: DistributionComparison
    public let decades: DistributionComparison
    public let consecutive: DistributionComparison
    public let repeatsFromPrevious: DistributionComparison
    public let sums: [Int]
    public let meanSum: Double
    public let theoreticalMeanSum: Double
    public let theoreticalSumSD: Double
    public let meanSpacing: Double
    public let theoreticalMeanSpacing: Double
    public let spacingHistogram: [Int]

    public var all: [DistributionComparison] { [evenOdd, lowHigh, sumBuckets, decades, consecutive, repeatsFromPrevious] }
}

public enum StructureAnalysis {
    /// Dokładny rozkład sumy 5 różnych liczb z 1…50: ways[s] = liczba podzbiorów o sumie s.
    public static let sumDistribution: [Double] = {
        let N = 50, k = 5, maxS = 240
        var dp = [[Double]](repeating: [Double](repeating: 0, count: maxS + 1), count: k + 1)
        dp[0][0] = 1
        for x in 1...N {
            for c in stride(from: k, through: 1, by: -1) {
                for s in stride(from: maxS, through: x, by: -1) { dp[c][s] += dp[c - 1][s - x] }
            }
        }
        let total = Combinatorics.choose(N, k)
        return dp[k].map { $0 / total }
    }()

    public static let sumBucketEdges: [Int] = [15, 90, 105, 115, 125, 135, 145, 160, 241]

    public static func analyze(_ draws: [Draw]) -> StructureReport {
        let sorted = draws.sorted { $0.day < $1.day }
        let n = sorted.count
        let hyper = (0...5).map { Combinatorics.hypergeometric(k: $0, N: 50, K: 25, n: 5) }
        var even = [Int](repeating: 0, count: 6), low = [Int](repeating: 0, count: 6)
        var decadeTotals = [Int](repeating: 0, count: 5)
        var consecutiveObs = [0, 0] // [brak par sąsiednich, co najmniej jedna]
        var repeats = [Int](repeating: 0, count: 6)
        var sums: [Int] = []
        var spacings: [Int] = []
        var spacingHist = [Int](repeating: 0, count: 46)
        var prev: Set<Int>? = nil
        for d in sorted {
            let s = d.main
            even[s.filter { $0 % 2 == 0 }.count] += 1
            low[s.filter { $0 <= 25 }.count] += 1
            for x in s { decadeTotals[min(4, (x - 1) / 10)] += 1 }
            var hasConsecutive = false
            for i in 1..<s.count {
                let g = s[i] - s[i - 1]
                if g == 1 { hasConsecutive = true }
                spacings.append(g)
                if g < spacingHist.count { spacingHist[g] += 1 }
            }
            consecutiveObs[hasConsecutive ? 1 : 0] += 1
            sums.append(s.reduce(0, +))
            if let p = prev { repeats[p.intersection(s).count] += 1 }
            prev = Set(s)
        }
        let pNoConsecutive = Combinatorics.choose(46, 5) / Combinatorics.choose(50, 5)
        let labels6 = (0...5).map { "\($0)" }
        let evenOdd = GoodnessOfFit.test(name: "parzyste/nieparzyste", categories: labels6.map { "\($0) parz." }, observed: even, probabilities: hyper)
        let lowHigh = GoodnessOfFit.test(name: "niskie (1–25)/wysokie", categories: labels6.map { "\($0) nisk." }, observed: low, probabilities: hyper)
        let decades = GoodnessOfFit.test(name: "dziesiątki", categories: ["1–10", "11–20", "21–30", "31–40", "41–50"],
                                         observed: decadeTotals, probabilities: [Double](repeating: 0.2, count: 5))
        let consecutive = GoodnessOfFit.test(name: "liczby kolejne", categories: ["brak", "≥1 para"], observed: consecutiveObs,
                                             probabilities: [pNoConsecutive, 1 - pNoConsecutive])
        let repeatProbs = (0...5).map { Combinatorics.hypergeometric(k: $0, N: 50, K: 5, n: 5) }
        let rep = GoodnessOfFit.test(name: "powtórzenia z poprzedniego", categories: labels6, observed: repeats, probabilities: repeatProbs)
        // sumy w przedziałach
        var bucketObs = [Int](repeating: 0, count: sumBucketEdges.count - 1)
        var bucketP = [Double](repeating: 0, count: sumBucketEdges.count - 1)
        var bucketLabels: [String] = []
        for b in 0..<(sumBucketEdges.count - 1) {
            let lo = sumBucketEdges[b], hi = sumBucketEdges[b + 1]
            bucketLabels.append("\(lo)–\(hi - 1)")
            bucketP[b] = (lo..<hi).reduce(0) { $0 + (($1 < sumDistribution.count) ? sumDistribution[$1] : 0) }
        }
        for s in sums {
            if let b = (0..<(sumBucketEdges.count - 1)).first(where: { s >= sumBucketEdges[$0] && s < sumBucketEdges[$0 + 1] }) { bucketObs[b] += 1 }
        }
        let sumTest = GoodnessOfFit.test(name: "suma liczb", categories: bucketLabels, observed: bucketObs, probabilities: bucketP)
        let theoMean = 127.5
        let theoVar = sumDistribution.enumerated().reduce(0.0) { $0 + $1.element * pow(Double($1.offset) - theoMean, 2) }
        return StructureReport(drawCount: n, evenOdd: evenOdd, lowHigh: lowHigh, sumBuckets: sumTest, decades: decades,
                               consecutive: consecutive, repeatsFromPrevious: rep, sums: sums,
                               meanSum: sums.isEmpty ? 0 : Double(sums.reduce(0, +)) / Double(sums.count),
                               theoreticalMeanSum: theoMean, theoreticalSumSD: theoVar.squareRoot(),
                               meanSpacing: spacings.isEmpty ? 0 : Double(spacings.reduce(0, +)) / Double(spacings.count),
                               theoreticalMeanSpacing: expectedMeanSpacing(),
                               spacingHistogram: spacingHist)
    }

    /// E[(max − min)/4] dla 5-elementowego podzbioru 1…50: E[max − min] = 4·(N+1)/(k+1) = 34, /4 = 8.5.
    static func expectedMeanSpacing() -> Double { 4.0 * 51.0 / 6.0 / 4.0 }
}

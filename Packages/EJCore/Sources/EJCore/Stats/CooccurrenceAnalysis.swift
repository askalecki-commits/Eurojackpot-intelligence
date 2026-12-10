import Foundation

public struct PairStat: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(a)-\(b)" }
    public let a: Int
    public let b: Int
    public let count: Int
    public let expected: Double
    /// count / expected
    public let lift: Double
    /// Dwustronna wartość p (aproksymacja Poissona dla rzadkich zdarzeń).
    public let pValue: Double
    public var adjustedP: Double = 1

    public init(a: Int, b: Int, count: Int, expected: Double, lift: Double, pValue: Double, adjustedP: Double = 1) {
        self.a = a; self.b = b; self.count = count; self.expected = expected; self.lift = lift
        self.pValue = pValue; self.adjustedP = adjustedP
    }
}

public struct TripleStat: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(numbers)" }
    public let numbers: [Int]
    public let count: Int
    public let expected: Double
}

public struct CooccurrenceReport: Codable, Sendable {
    public let drawCount: Int
    public let poolSize: Int
    /// Macierz (poolSize+1)×(poolSize+1) liczby wspólnych wystąpień; indeks 0 nieużywany.
    public let matrix: [[Int]]
    public let expectedPairCount: Double
    public let topPairs: [PairStat]
    public let bottomPairs: [PairStat]
    public let topTriples: [TripleStat]
    public let expectedTripleCount: Double
    /// Liczba par istotnych po korekcie Benjaminiego–Hochberga (q = 0.05).
    public let significantPairsBH: Int
    public let repeatedFullCombinations: Int
    public let repeatedMainCombinations: [[Int]]
    public let euroPairs: [PairStat]
    public let euroRuleSetId: String
}

public enum CooccurrenceAnalysis {
    public static func analyze(_ draws: [Draw], lastN: Int? = nil, euroRules: RuleSet = RuleBook.current) -> CooccurrenceReport {
        let sorted = draws.sorted { $0.day < $1.day }
        let window = lastN.map { Array(sorted.suffix($0)) } ?? sorted
        let n = window.count
        let K = 50
        var m = [[Int]](repeating: [Int](repeating: 0, count: K + 1), count: K + 1)
        var triples: [[Int]: Int] = [:]
        for d in window {
            let s = d.main
            for i in 0..<s.count {
                for j in (i + 1)..<s.count {
                    m[s[i]][s[j]] += 1; m[s[j]][s[i]] += 1
                    for l in (j + 1)..<s.count { triples[[s[i], s[j], s[l]], default: 0] += 1 }
                }
            }
        }
        // P(para w losowaniu) = C(48,3)/C(50,5) = 5·4/(50·49)
        let pPair = 20.0 / 2450.0
        let ePair = Double(n) * pPair
        var pairs: [PairStat] = []
        for a in 1..<K { for b in (a + 1)...K {
            let c = m[a][b]
            pairs.append(PairStat(a: a, b: b, count: c, expected: ePair, lift: ePair > 0 ? Double(c) / ePair : 0,
                                  pValue: poissonTwoSided(c, lambda: ePair)))
        } }
        let adj = MultipleTesting.adjust(pairs.map(\.pValue), method: .benjaminiHochberg)
        for i in pairs.indices { pairs[i].adjustedP = adj[i] }
        let sig = adj.filter { $0 < 0.05 }.count
        // P(trójka) = 5·4·3/(50·49·48)
        let eTriple = Double(n) * 60.0 / 117_600.0
        let topTriples = triples.sorted { ($0.value, $1.key.description) > ($1.value, $0.key.description) }.prefix(20)
            .map { TripleStat(numbers: $0.key, count: $0.value, expected: eTriple) }
        // powtórzenia kombinacji
        var mainCombos: [[Int]: Int] = [:]
        var fullCombos: [String: Int] = [:]
        for d in window {
            mainCombos[d.main, default: 0] += 1
            fullCombos["\(d.main)|\(d.euro)", default: 0] += 1
        }
        let repeatedMain = mainCombos.filter { $0.value > 1 }.map(\.key).sorted { $0.description < $1.description }
        let repeatedFull = fullCombos.values.filter { $0 > 1 }.count
        // pary liczb dodatkowych – tylko w obrębie okresu zasad
        let era = window.filter { $0.ruleSetId == euroRules.id }
        var euroCounts: [String: Int] = [:]
        for d in era where d.euro.count == 2 { euroCounts["\(d.euro[0])-\(d.euro[1])", default: 0] += 1 }
        let E = euroRules.euroMax
        let pEuroPair = 1.0 / Combinatorics.choose(E, 2)
        let eEuro = Double(era.count) * pEuroPair
        var euroPairs: [PairStat] = []
        for a in 1..<E { for b in (a + 1)...E {
            let c = euroCounts["\(a)-\(b)"] ?? 0
            euroPairs.append(PairStat(a: a, b: b, count: c, expected: eEuro, lift: eEuro > 0 ? Double(c) / eEuro : 0,
                                      pValue: poissonTwoSided(c, lambda: eEuro)))
        } }
        let eAdj = MultipleTesting.adjust(euroPairs.map(\.pValue), method: .benjaminiHochberg)
        for i in euroPairs.indices { euroPairs[i].adjustedP = eAdj[i] }
        let byLift = pairs.sorted { ($0.count, $1.a) > ($1.count, $0.a) }
        return CooccurrenceReport(drawCount: n, poolSize: K, matrix: m, expectedPairCount: ePair,
                                  topPairs: Array(byLift.prefix(20)), bottomPairs: Array(byLift.suffix(20).reversed()),
                                  topTriples: Array(topTriples), expectedTripleCount: eTriple, significantPairsBH: sig,
                                  repeatedFullCombinations: repeatedFull, repeatedMainCombinations: repeatedMain,
                                  euroPairs: euroPairs.sorted { $0.count > $1.count }, euroRuleSetId: euroRules.id)
    }

    /// Dwustronna wartość p dla obserwacji k w rozkładzie Poissona(λ) (metoda „minimum likelihood”).
    public static func poissonTwoSided(_ k: Int, lambda: Double) -> Double {
        guard lambda > 0 else { return k == 0 ? 1 : 0 }
        func pmf(_ i: Int) -> Double { exp(Double(i) * log(lambda) - lambda - SpecialFunctions.lnGamma(Double(i + 1))) }
        let pk = pmf(k)
        var total = 0.0
        let upper = Int(lambda + 12 * lambda.squareRoot() + 20)
        for i in 0...max(upper, k + 1) {
            let pi = pmf(i)
            if pi <= pk * (1 + 1e-7) { total += pi }
        }
        return min(1, total)
    }
}

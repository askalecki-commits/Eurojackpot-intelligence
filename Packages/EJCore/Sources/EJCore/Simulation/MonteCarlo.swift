import Foundation

public struct MonteCarloConfig: Codable, Hashable, Sendable {
    public var simulations: Int
    public var ticketsPerSimulation: Int
    public var seed: UInt64
    public var chunks: Int
    public init(simulations: Int = 100_000, ticketsPerSimulation: Int = 1, seed: UInt64 = 7, chunks: Int = 8) {
        self.simulations = simulations; self.ticketsPerSimulation = ticketsPerSimulation; self.seed = seed; self.chunks = chunks
    }
    public static let presets = [10_000, 100_000, 1_000_000]
}

public struct TierEstimate: Codable, Hashable, Identifiable, Sendable {
    public var id: Int { tier }
    public let tier: Int
    public let label: String
    public let count: Int
    public let estimate: Double
    public let ci: ConfidenceInterval
    public let theoretical: Double
}

public struct MonteCarloStrategyResult: Codable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let tickets: Int
    public let mainHitCounts: [Int]
    public let euroHitCounts: [Int]
    public let tiers: [TierEstimate]
    public let anyPrizeRate: Double
    public let anyPrizeCI: ConfidenceInterval
    public let meanMainHits: Double
    public let meanMainHitsCI: ConfidenceInterval
    /// Test zgodności rozkładu trafień głównych z rozkładem teoretycznym (hipergeometrycznym).
    public let chiSquareVsTheory: Double
    public let pValueVsTheory: Double
}

public struct MonteCarloReport: Codable, Sendable {
    public let config: MonteCarloConfig
    public let durationSeconds: Double
    public let results: [MonteCarloStrategyResult]
    public let theoreticalMainHits: [Double]
    public let note: String
}

/// Symulacja Monte Carlo: losowania generowane przez uczciwy generator (model referencyjny loterii),
/// strategie generują zestawy wg swoich rozkładów. Liczby kodowane jako maski bitowe UInt64 – trafienia
/// liczone instrukcją popcount (wydajność i niskie zużycie pamięci: O(1) na symulację).
public enum MonteCarlo {
    struct Accumulator {
        var main = [Int](repeating: 0, count: 6)
        var euro = [Int](repeating: 0, count: 3)
        var tiers = [Int](repeating: 0, count: 13)
        var tickets = 0
        var hitsSum = 0.0, hitsSq = 0.0
        mutating func add(_ o: Accumulator) {
            for i in 0..<6 { main[i] += o.main[i] }
            for i in 0..<3 { euro[i] += o.euro[i] }
            for i in 0..<13 { tiers[i] += o.tiers[i] }
            tickets += o.tickets; hitsSum += o.hitsSum; hitsSq += o.hitsSq
        }
    }

    @inline(__always) static func mask(_ xs: [Int]) -> UInt64 { xs.reduce(UInt64(0)) { $0 | (1 << UInt64($1)) } }

    /// Alias-sampler Walkera nie jest potrzebny: dla 50 elementów wystarczy kumulacyjna tablica wag.
    static func sampleMask<G: RandomNumberGenerator>(weights: [Double], k: Int, uniform: Bool, rng: inout G) -> UInt64 {
        if uniform {
            var m: UInt64 = 0, c = 0
            while c < k {
                let x = Int.random(in: 1...weights.count, using: &rng)
                let b: UInt64 = 1 << UInt64(x)
                if m & b == 0 { m |= b; c += 1 }
            }
            return m
        }
        return mask(Sampling.weightedSubset(k: k, weights: weights, using: &rng) ?? Sampling.uniformSubset(k: k, of: weights.count, using: &rng))
    }

    static func runChunk(dist: NumberDistribution, uniform: Bool, rules: RuleSet, sims: Int, tickets: Int, seed: UInt64) -> Accumulator {
        var rng = Xoshiro256(seed: seed)
        var acc = Accumulator()
        let uM = [Double](repeating: 1, count: rules.mainMax), uE = [Double](repeating: 1, count: rules.euroMax)
        for i in 0..<sims {
            if i % 4096 == 0 && Task.isCancelled { break }
            let drawM = sampleMask(weights: uM, k: rules.mainCount, uniform: true, rng: &rng)
            let drawE = sampleMask(weights: uE, k: rules.euroCount, uniform: true, rng: &rng)
            for _ in 0..<tickets {
                let tM = sampleMask(weights: dist.main, k: rules.mainCount, uniform: uniform, rng: &rng)
                let tE = sampleMask(weights: dist.euro, k: rules.euroCount, uniform: uniform, rng: &rng)
                let hm = (drawM & tM).nonzeroBitCount, he = (drawE & tE).nonzeroBitCount
                acc.main[hm] += 1; acc.euro[he] += 1
                acc.tiers[PrizeTiers.tier(main: hm, euro: he) ?? 0] += 1
                acc.tickets += 1
                acc.hitsSum += Double(hm); acc.hitsSq += Double(hm * hm)
            }
        }
        return acc
    }

    public static func run(strategies: [(name: String, model: PredictiveModel)], history: [Draw], config: MonteCarloConfig,
                           rules: RuleSet = RuleBook.current) async -> MonteCarloReport {
        let start = Date()
        var results: [MonteCarloStrategyResult] = []
        let chunks = max(1, config.chunks)
        for (si, s) in strategies.enumerated() {
            let dist = s.model.distribution(history: history, rules: rules)
            let isUniform = s.model.config.family == .uniform
            let per = config.simulations / chunks
            let acc = await withTaskGroup(of: Accumulator.self) { group in
                for c in 0..<chunks {
                    let n = c == chunks - 1 ? config.simulations - per * (chunks - 1) : per
                    let seed = config.seed &+ UInt64(si * 1_000_003 + c * 7919)
                    group.addTask { MonteCarlo.runChunk(dist: dist, uniform: isUniform, rules: rules, sims: n, tickets: config.ticketsPerSimulation, seed: seed) }
                }
                var total = Accumulator()
                for await a in group { total.add(a) }
                return total
            }
            results.append(summarize(name: s.name, acc: acc, rules: rules))
        }
        let theo = (0...5).map { Combinatorics.hypergeometric(k: $0, N: rules.mainMax, K: rules.mainCount, n: rules.mainCount) }
        return MonteCarloReport(config: config, durationSeconds: Date().timeIntervalSince(start), results: results, theoreticalMainHits: theo,
                                note: "Losowania symulowane uczciwym generatorem. Przy niezależnych losowaniach rozkład trafień każdej strategii " +
                                      "jest identyczny z teoretycznym – różnice mieszczą się w przedziałach ufności.")
    }

    static func summarize(name: String, acc: Accumulator, rules: RuleSet) -> MonteCarloStrategyResult {
        let n = acc.tickets
        let tiers = PrizeTiers.tiers(for: rules).map { t in
            TierEstimate(tier: t.tier, label: t.label, count: acc.tiers[t.tier], estimate: n > 0 ? Double(acc.tiers[t.tier]) / Double(n) : 0,
                         ci: Descriptive.wilson(successes: acc.tiers[t.tier], trials: n), theoretical: t.probability)
        }
        let anyCount = acc.tiers[1...].reduce(0, +)
        let mean = n > 0 ? acc.hitsSum / Double(n) : 0
        let variance = n > 1 ? (acc.hitsSq - Double(n) * mean * mean) / Double(n - 1) : 0
        let se = (max(0, variance) / Double(max(1, n))).squareRoot()
        let z = SpecialFunctions.normalQuantile(0.975)
        let probs = (0...5).map { Combinatorics.hypergeometric(k: $0, N: rules.mainMax, K: rules.mainCount, n: rules.mainCount) }
        let gof = GoodnessOfFit.test(name: name, categories: (0...5).map(String.init), observed: acc.main, probabilities: probs)
        return MonteCarloStrategyResult(name: name, tickets: n, mainHitCounts: acc.main, euroHitCounts: acc.euro, tiers: tiers,
                                        anyPrizeRate: n > 0 ? Double(anyCount) / Double(n) : 0,
                                        anyPrizeCI: Descriptive.wilson(successes: anyCount, trials: n),
                                        meanMainHits: mean, meanMainHitsCI: ConfidenceInterval(lower: mean - z * se, upper: mean + z * se, level: 0.95),
                                        chiSquareVsTheory: gof.chiSquare, pValueVsTheory: gof.pValue)
    }
}

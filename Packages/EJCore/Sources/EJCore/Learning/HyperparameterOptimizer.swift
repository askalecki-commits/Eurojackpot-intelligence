import Foundation

/// Chronologiczny podział danych dla uczenia/strojenia:
/// [0, validationStart) – tylko historia; [validationStart, holdoutStart) – strojenie;
/// [holdoutStart, n) – niezależny zbiór testowy (nigdy nie używany do wyboru parametrów).
public struct ChronologicalSplit: Codable, Hashable, Sendable {
    public let validation: Range<Int>
    public let holdout: Range<Int>

    public static func standard(count n: Int, minHistory: Int = 100, holdoutFraction: Double = 0.25, validationDraws: Int = 150) -> ChronologicalSplit {
        let holdoutLen = max(20, Int(Double(max(0, n - minHistory)) * holdoutFraction))
        let holdoutStart = max(minHistory, n - holdoutLen)
        let validationStart = max(minHistory, holdoutStart - validationDraws)
        return ChronologicalSplit(validation: validationStart..<holdoutStart, holdout: holdoutStart..<n)
    }
}

public struct CandidateEvaluation: Codable, Hashable, Sendable {
    public let config: ModelConfig
    public let validationSkill: Double
    public let validationP: Double
}

public struct OptimizationResult: Codable, Sendable {
    public let family: ModelFamily
    public let method: String
    public let evaluated: [CandidateEvaluation]
    public let best: CandidateEvaluation?
    public let holdoutSkill: Double?
    public let holdoutP: Double?
    public let holdoutDraws: Int
    /// validation − holdout; duża dodatnia różnica = przeuczenie.
    public let overfitGap: Double?
    public let overfitDetected: Bool
}

/// Optymalizacja hiperparametrów: losowe przeszukiwanie (AutoML) lub algorytm genetyczny.
/// Funkcja celu: Brier Skill Score na zbiorze walidacyjnym (właściwa reguła oceny probabilistycznej),
/// a NIE liczba historycznych trafień – optymalizacja trafień łatwo tworzy pozorną skuteczność.
public enum HyperparameterOptimizer {
    public enum Method: String, Codable, Sendable { case randomSearch, genetic }

    static func randomConfig<G: RandomNumberGenerator>(_ family: ModelFamily, base: ModelConfig, rng: inout G) -> ModelConfig {
        var p = base.params
        for (k, r) in ModelFactory.searchSpace(family) {
            var v = Double.random(in: r, using: &rng)
            if ModelFactory.integerParams.contains(k) { v = v.rounded() }
            p[k] = v
        }
        return ModelConfig(family: family, params: p, members: base.members)
    }

    static func mutate<G: RandomNumberGenerator>(_ c: ModelConfig, rate: Double, rng: inout G) -> ModelConfig {
        var p = c.params
        for (k, r) in ModelFactory.searchSpace(c.family) {
            guard Double.random(in: 0..<1, using: &rng) < rate else { continue }
            let span = r.upperBound - r.lowerBound
            var v = (p[k] ?? r.lowerBound) + Double.random(in: -0.2...0.2, using: &rng) * span
            v = min(r.upperBound, max(r.lowerBound, v))
            if ModelFactory.integerParams.contains(k) { v = v.rounded() }
            p[k] = v
        }
        return ModelConfig(family: c.family, params: p, members: c.members)
    }

    static func crossover<G: RandomNumberGenerator>(_ a: ModelConfig, _ b: ModelConfig, rng: inout G) -> ModelConfig {
        var p = a.params
        for (k, v) in b.params where Bool.random(using: &rng) { p[k] = v }
        return ModelConfig(family: a.family, params: p, members: a.members)
    }

    static func score(_ c: ModelConfig, draws: [Draw], range: Range<Int>, tickets: Int, refit: Int) -> CandidateEvaluation {
        let cfg = BacktestConfig(range: range, ticketsPerDraw: tickets, randomRepetitions: 0, minHistory: 30, refitEvery: refit, seed: 99)
        let r = Backtester.evaluate(model: ModelFactory.make(c), draws: draws, config: cfg)
        return CandidateEvaluation(config: c, validationSkill: r.brierSkill, validationP: r.significance.brierPValue)
    }

    public static func optimize(family: ModelFamily, base: ModelConfig, draws: [Draw], split: ChronologicalSplit,
                                method: Method, budget: Int, seed: UInt64, refitEvery: Int = 5,
                                isCancelled: () -> Bool = { Task.isCancelled }) -> OptimizationResult {
        let sorted = draws.sorted { $0.day < $1.day }
        var rng = Xoshiro256(seed: seed)
        var evaluated: [CandidateEvaluation] = []
        guard !ModelFactory.searchSpace(family).isEmpty, budget > 0, !split.validation.isEmpty else {
            return OptimizationResult(family: family, method: method.rawValue, evaluated: [], best: nil, holdoutSkill: nil, holdoutP: nil,
                                      holdoutDraws: 0, overfitGap: nil, overfitDetected: false)
        }
        switch method {
        case .randomSearch:
            evaluated.append(score(base, draws: sorted, range: split.validation, tickets: 2, refit: refitEvery))
            for _ in 1..<budget where !isCancelled() {
                evaluated.append(score(randomConfig(family, base: base, rng: &rng), draws: sorted, range: split.validation, tickets: 2, refit: refitEvery))
            }
        case .genetic:
            let popSize = max(4, min(8, budget / 3))
            var population = [base] + (1..<popSize).map { _ in randomConfig(family, base: base, rng: &rng) }
            var used = 0
            while used < budget && !isCancelled() {
                let scored = population.map { c -> CandidateEvaluation in
                    used += 1
                    return score(c, draws: sorted, range: split.validation, tickets: 2, refit: refitEvery)
                }
                evaluated.append(contentsOf: scored)
                let elite = scored.sorted { $0.validationSkill > $1.validationSkill }.prefix(max(2, popSize / 2)).map(\.config)
                var next = Array(elite)
                while next.count < popSize {
                    let a = elite.randomElement(using: &rng)!, b = elite.randomElement(using: &rng)!
                    next.append(mutate(crossover(a, b, rng: &rng), rate: 0.5, rng: &rng))
                }
                population = next
            }
        }
        guard let best = evaluated.max(by: { $0.validationSkill < $1.validationSkill }) else {
            return OptimizationResult(family: family, method: method.rawValue, evaluated: evaluated, best: nil, holdoutSkill: nil, holdoutP: nil,
                                      holdoutDraws: 0, overfitGap: nil, overfitDetected: false)
        }
        // Jednorazowa ocena zwycięzcy na niezależnym zbiorze testowym
        let hcfg = BacktestConfig(range: split.holdout, ticketsPerDraw: 10, randomRepetitions: 100, minHistory: 30, refitEvery: refitEvery, seed: 4242)
        let h = Backtester.evaluate(model: ModelFactory.make(best.config), draws: sorted, config: hcfg)
        let gap = best.validationSkill - h.brierSkill
        // Przeuczenie: wynik walidacyjny wyraźnie lepszy, a testowy nie lepszy od losowego.
        let overfit = best.validationSkill > 0 && (h.brierSkill <= 0 || gap > abs(best.validationSkill) * 0.5)
        return OptimizationResult(family: family, method: method.rawValue, evaluated: evaluated, best: best, holdoutSkill: h.brierSkill,
                                  holdoutP: h.significance.brierPValue, holdoutDraws: h.testedDraws, overfitGap: gap, overfitDetected: overfit)
    }

    /// Wagi ensemble wyznaczane na zbiorze walidacyjnym: odwrotność straty Briera względem losowego,
    /// tylko dla składowych z dodatnim skill (pozostałe dostają wagę 0; gdy brak – równe wagi).
    public static func ensembleWeights(members: [ModelConfig], draws: [Draw], split: ChronologicalSplit) -> [Double] {
        let skills = members.map { score($0, draws: draws, range: split.validation, tickets: 1, refit: 5).validationSkill }
        let pos = skills.map { max(0, $0) }
        let total = pos.reduce(0, +)
        return total > 0 ? pos.map { $0 / total } : [Double](repeating: 1 / Double(max(1, members.count)), count: members.count)
    }
}

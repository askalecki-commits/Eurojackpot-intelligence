import Foundation

public struct BacktestConfig: Codable, Hashable, Sendable {
    /// Liczba ostatnich losowań w zbiorze testowym (walk-forward). Ignorowane, gdy podano `range`.
    public var testDraws: Int
    /// Jawny zakres indeksów docelowych [lower, upper) w chronologicznie posortowanej historii.
    public var range: Range<Int>?
    /// Identyczna liczba zestawów na losowanie dla każdego modelu.
    public var ticketsPerDraw: Int
    /// Liczba powtórzeń generatora losowego dla rozkładu referencyjnego.
    public var randomRepetitions: Int
    /// Minimalna historia przed pierwszym celem.
    public var minHistory: Int
    /// Co ile losowań model jest ponownie dopasowywany (1 = przed każdym losowaniem).
    public var refitEvery: Int
    public var seed: UInt64

    public init(testDraws: Int = 200, range: Range<Int>? = nil, ticketsPerDraw: Int = 10, randomRepetitions: Int = 200,
                minHistory: Int = 100, refitEvery: Int = 1, seed: UInt64 = 20120323) {
        self.testDraws = testDraws; self.range = range; self.ticketsPerDraw = ticketsPerDraw
        self.randomRepetitions = randomRepetitions; self.minHistory = minHistory; self.refitEvery = refitEvery; self.seed = seed
    }
}

public struct SignificanceSummary: Codable, Hashable, Sendable {
    /// Jednostronna wartość p: H1 = model lepszy od losowego (niższy Brier).
    public let brierPValue: Double
    /// Jednostronna empiryczna wartość p dla średniej liczby trafień (vs powtórzony generator losowy).
    public let hitsEmpiricalP: Double
    public var holmP: Double
    public var significant: Bool
}

public struct ModelBacktestResult: Codable, Identifiable, Sendable {
    public var id: String { fingerprint }
    public let fingerprint: String
    public let family: ModelFamily
    public let testedDraws: Int
    public let ticketsPerDraw: Int
    public let firstDay: DrawDay?
    public let lastDay: DrawDay?
    public let meanMainHits: Double
    public let meanMainHitsCI: ConfidenceInterval
    public let expectedMainHits: Double
    public let meanEuroHits: Double
    /// Rozkład trafień liczb głównych (indeks = liczba trafień 0…5) dla wszystkich zestawów.
    public let mainHitDistribution: [Int]
    /// Liczba zestawów w klasach wygranych 1…12 (indeks 0 = brak wygranej).
    public let tierCounts: [Int]
    public let brierMain: Double
    public let brierUniform: Double
    /// Brier Skill Score = 1 − Brier/Brier_losowy (dodatni = lepiej niż losowo).
    public let brierSkill: Double
    public let brierDiffCI: ConfidenceInterval
    public let differenceVsRandom: Double
    public let randomNullMean: Double
    public let randomNullSD: Double
    public let randomNull95: ConfidenceInterval
    public var significance: SignificanceSummary
    /// Skumulowana średnia trafień w czasie (do wykresu), co najwyżej 200 punktów.
    public let cumulativeHits: [Double]
    public let cumulativeRandomExpectation: Double
}

public struct BacktestReport: Codable, Sendable {
    public let config: BacktestConfig
    public let createdAt: Date
    public let results: [ModelBacktestResult]
    public let recommendedFamily: ModelFamily
    public let recommendedFingerprint: String
    public let anyModelBeatsRandom: Bool
    public let verdict: String

    public var ranking: [ModelBacktestResult] {
        results.sorted { ($0.brierSkill, $0.meanMainHits) > ($1.brierSkill, $1.meanMainHits) }
    }
}

public enum Backtester {
    /// Zakres celów walk-forward dla historii o długości n.
    public static func targetRange(count n: Int, config: BacktestConfig) -> Range<Int> {
        if let r = config.range { return max(config.minHistory, r.lowerBound)..<min(n, r.upperBound) }
        let lower = max(config.minHistory, n - config.testDraws)
        return lower..<max(lower, n)
    }

    /// Ocena jednego modelu metodą walk-forward. Model w kroku t widzi wyłącznie `draws[0..<t]`.
    public static func evaluate(model: PredictiveModel, draws: [Draw], config: BacktestConfig,
                                progress: ((Double) -> Void)? = nil) -> ModelBacktestResult {
        let sorted = draws.sorted { $0.day < $1.day }
        let range = targetRange(count: sorted.count, config: config)
        var rng = Xoshiro256(seed: config.seed ^ UInt64(truncatingIfNeeded: model.config.fingerprint.hashValueStable))
        var perDrawHits: [Double] = []
        var brierModel: [Double] = [], brierUni: [Double] = []
        var euroHitsTotal = 0.0, euroTickets = 0.0
        var hitDist = [Int](repeating: 0, count: 6)
        var tiers = [Int](repeating: 0, count: 13)
        var cumulative: [Double] = []
        var cached: NumberDistribution? = nil
        var sinceRefit = Int.max
        for (step, t) in range.enumerated() {
            if Task.isCancelled { break }
            let target = sorted[t]
            guard let rules = RuleBook.rules(id: target.ruleSetId) else { continue }
            if sinceRefit >= config.refitEvery || cached?.ruleSetId != rules.id {
                // ŚCISŁE ODCIĘCIE: tylko losowania przed celem (ochrona przed data leakage)
                cached = model.distribution(history: Array(sorted[0..<t]), rules: rules)
                sinceRefit = 0
            }
            sinceRefit += 1
            guard let dist = cached else { continue }
            let tickets = model.tickets(count: config.ticketsPerDraw, distribution: dist, rules: rules, using: &rng)
            var hitsSum = 0.0
            for tk in tickets {
                let h = tk.hits(against: target)
                hitsSum += Double(h.main)
                hitDist[h.main] += 1
                euroHitsTotal += Double(h.euro); euroTickets += 1
                tiers[PrizeTiers.tier(main: h.main, euro: h.euro) ?? 0] += 1
            }
            perDrawHits.append(tickets.isEmpty ? 0 : hitsSum / Double(tickets.count))
            brierModel.append(dist.brierMain(target))
            brierUni.append(NumberDistribution.uniform(rules).brierMain(target))
            cumulative.append(Descriptive.mean(perDrawHits))
            progress?(Double(step + 1) / Double(max(1, range.count)))
        }
        let expected = PrizeTiers.expectedMainHits()
        let meanHits = Descriptive.mean(perDrawHits)
        // Rozkład referencyjny: powtórzony generator losowy z identyczną liczbą zestawów na tych samych losowaniach
        let targets = range.map { sorted[$0] }.prefix(perDrawHits.count)
        var nullMeans: [Double] = []
        var nullRng = Xoshiro256(seed: config.seed &+ 0xA5A5)
        for _ in 0..<config.randomRepetitions {
            var total = 0.0
            for d in targets {
                for _ in 0..<config.ticketsPerDraw {
                    let m = Sampling.uniformSubset(k: 5, of: 50, using: &nullRng)
                    total += Double(Set(m).intersection(d.main).count)
                }
            }
            nullMeans.append(total / Double(max(1, targets.count * config.ticketsPerDraw)))
        }
        let exceed = nullMeans.filter { $0 >= meanHits }.count
        let empiricalP = Double(exceed + 1) / Double(nullMeans.count + 1)
        // Sparowany test Briera (jednostronny): d_t = Brier_model − Brier_losowy; H1: E[d] < 0
        let diffs = zip(brierModel, brierUni).map { $0 - $1 }
        let mD = Descriptive.mean(diffs), sdD = Descriptive.standardDeviation(diffs)
        var brierP = 0.5
        if diffs.count > 2 {
            if sdD > 1e-15 {
                let tStat = mD / (sdD / Double(diffs.count).squareRoot())
                let two = SpecialFunctions.studentTTwoSidedP(tStat, df: Double(diffs.count - 1))
                brierP = tStat < 0 ? two / 2 : 1 - two / 2
            } else {
                brierP = mD < 0 ? 0 : (mD > 0 ? 1 : 0.5) // identyczny z losowym → brak przewagi
                if abs(mD) < 1e-15 { brierP = 1 }
            }
        }
        let bM = Descriptive.mean(brierModel), bU = Descriptive.mean(brierUni)
        let stepPts = max(1, cumulative.count / 200)
        let cumDown = stride(from: 0, to: cumulative.count, by: stepPts).map { cumulative[$0] }
        return ModelBacktestResult(
            fingerprint: model.config.fingerprint, family: model.config.family, testedDraws: perDrawHits.count,
            ticketsPerDraw: config.ticketsPerDraw, firstDay: targets.first?.day, lastDay: targets.last?.day,
            meanMainHits: meanHits, meanMainHitsCI: Descriptive.meanCI(perDrawHits), expectedMainHits: expected,
            meanEuroHits: euroTickets > 0 ? euroHitsTotal / euroTickets : 0, mainHitDistribution: hitDist, tierCounts: tiers,
            brierMain: bM, brierUniform: bU, brierSkill: bU > 0 ? 1 - bM / bU : 0, brierDiffCI: Descriptive.meanCI(diffs),
            differenceVsRandom: meanHits - expected, randomNullMean: Descriptive.mean(nullMeans),
            randomNullSD: Descriptive.standardDeviation(nullMeans),
            randomNull95: ConfidenceInterval(lower: Descriptive.quantile(nullMeans, 0.025), upper: Descriptive.quantile(nullMeans, 0.975), level: 0.95),
            significance: SignificanceSummary(brierPValue: brierP, hitsEmpiricalP: empiricalP, holmP: 1, significant: false),
            cumulativeHits: cumDown, cumulativeRandomExpectation: expected)
    }

    /// Ocena wielu modeli na identycznym zbiorze testowym + korekta Holma + rekomendacja.
    /// Model uznaje się za lepszy od losowego tylko, gdy skorygowana wartość p (Brier) < alpha
    /// ORAZ średnia trafień nie jest niższa od oczekiwanej.
    public static func compare(models: [PredictiveModel], draws: [Draw], config: BacktestConfig, alpha: Double = 0.05,
                               progress: ((String, Double) -> Void)? = nil) -> BacktestReport {
        var results = models.map { m in
            evaluate(model: m, draws: draws, config: config) { progress?(m.config.family.displayName, $0) }
        }
        return finalize(results: &results, config: config, alpha: alpha)
    }

    /// Wersja równoległa (TaskGroup) – używana w aplikacji.
    public static func compareConcurrently(models: [PredictiveModel], draws: [Draw], config: BacktestConfig, alpha: Double = 0.05) async -> BacktestReport {
        var results = await withTaskGroup(of: (Int, ModelBacktestResult).self) { group in
            for (i, m) in models.enumerated() {
                group.addTask { (i, Backtester.evaluate(model: m, draws: draws, config: config)) }
            }
            var out: [(Int, ModelBacktestResult)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return finalize(results: &results, config: config, alpha: alpha)
    }

    static func finalize(results: inout [ModelBacktestResult], config: BacktestConfig, alpha: Double) -> BacktestReport {
        let candidates = results.indices.filter { results[$0].family != .uniform }
        let holm = MultipleTesting.adjust(candidates.map { results[$0].significance.brierPValue }, method: .holm)
        for (j, i) in candidates.enumerated() {
            results[i].significance.holmP = holm[j]
            results[i].significance.significant = holm[j] < alpha && results[i].meanMainHits >= results[i].expectedMainHits
        }
        let winners = candidates.filter { results[$0].significance.significant }
            .sorted { results[$0].brierSkill > results[$1].brierSkill }
        let anyWins = !winners.isEmpty
        let rec = anyWins ? results[winners[0]] : nil
        let verdict: String
        if let r = rec {
            verdict = "Model \(r.family.displayName) wykazał istotną statystycznie przewagę nad generatorem losowym " +
                String(format: "(Brier skill %.4f%%, p Holma = %.4f) na %d losowaniach poza zbiorem treningowym. ", r.brierSkill * 100, r.significance.holmP, r.testedDraws) +
                "Wynik wymaga potwierdzenia prospektywnego na przyszłych losowaniach."
        } else {
            verdict = "Żaden model nie wykazał wiarygodnej przewagi nad generatorem losowym (po korekcie Holma). " +
                "Metodą domyślną pozostaje generator losowy. Jest to zgodne z założeniem, że losowania są niezależne."
        }
        return BacktestReport(config: config, createdAt: Date(), results: results,
                              recommendedFamily: rec?.family ?? .uniform,
                              recommendedFingerprint: rec?.fingerprint ?? UniformModel().config.fingerprint,
                              anyModelBeatsRandom: anyWins, verdict: verdict)
    }
}

extension String {
    /// Stabilny (międzyuruchomieniowy) skrót FNV-1a – `hashValue` Swifta jest losowo zasiewany.
    var hashValueStable: UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }
}

import Foundation

public enum HypothesisStatus: String, Codable, Sendable {
    /// Istotna po korekcie FDR ORAZ zreplikowana w drugiej (późniejszej) połowie danych.
    case confirmed
    /// Brak istotności.
    case rejected
    /// Istotna w jednej połowie, niezreplikowana.
    case inconclusive
}

public struct Experiment: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let hypothesisId: String
    public let fingerprint: String
    public let title: String
    public let date: Date
    public let drawCount: Int
    public let statistic: Double
    public let pValue: Double
    public var qValue: Double
    public let replicationP: Double?
    public var status: HypothesisStatus
    public let effect: String
    public var proposal: String?
}

/// Rejestr eksperymentów (pamięć agenta). Zapobiega powtarzaniu testów na tych samych danych
/// i stosuje „wycofanie” (backoff) dla hipotez wielokrotnie odrzuconych.
public struct ExperimentRegistry: Codable, Sendable {
    public private(set) var experiments: [Experiment] = []
    public init(experiments: [Experiment] = []) { self.experiments = experiments }

    public mutating func add(_ e: Experiment) { experiments.append(e) }

    /// Czy warto ponownie uruchomić hipotezę przy obecnej liczbie losowań.
    public func shouldRun(hypothesisId: String, fingerprint: String, drawCount: Int) -> Bool {
        let past = experiments.filter { $0.hypothesisId == hypothesisId }.sorted { $0.date < $1.date }
        if past.contains(where: { $0.fingerprint == fingerprint }) { return false } // identyczny test już wykonano
        guard let last = past.last else { return true }
        let consecutiveRejections = past.reversed().prefix { $0.status == .rejected }.count
        // im więcej kolejnych odrzuceń, tym więcej nowych danych potrzeba do ponownego testu
        let required = consecutiveRejections >= 3 ? 50 : (consecutiveRejections >= 1 ? 10 : 1)
        return drawCount - last.drawCount >= required
    }

    public var confirmedCount: Int { experiments.filter { $0.status == .confirmed }.count }
}

/// Wewnętrzny agent badawczy: generuje hipotezy, testuje je, dokumentuje i odrzuca niepotwierdzone.
public enum ResearchAgent {
    struct Hypothesis {
        let id: String
        let title: String
        let params: String
        /// Zwraca (statystyka, p, opis efektu) dla danego fragmentu historii.
        let test: ([Draw]) -> (Double, Double, String)
        let proposal: String
    }

    /// Test walk-forward: czy zbiór liczb wybieranych regułą `select` (z historii < t) trafia częściej niż losowo.
    static func selectionTest(_ draws: [Draw], setSize: Int, minHistory: Int, select: ([Draw]) -> Set<Int>) -> (Double, Double, String) {
        guard draws.count > minHistory + 10 else { return (0, 1, "za mało danych") }
        var hits: [Double] = []
        for t in minHistory..<draws.count {
            let s = select(Array(draws[0..<t]))
            hits.append(Double(Set(draws[t].main).intersection(s).count))
        }
        let expected = 5.0 * Double(setSize) / 50.0
        // wariancja hipergeometryczna: n=5 losowanych, K=setSize sukcesów, N=50
        let variance = 5.0 * (Double(setSize) / 50) * (1 - Double(setSize) / 50) * 45.0 / 49.0
        let mean = Descriptive.mean(hits)
        let z = (mean - expected) / (variance / Double(hits.count)).squareRoot()
        return (z, SpecialFunctions.twoSidedNormalP(z), String(format: "średnio %.3f trafień vs %.3f oczekiwanych", mean, expected))
    }

    static func topByCount(_ h: [Draw], window: Int, k: Int, ascending: Bool) -> Set<Int> {
        var c = [Int](repeating: 0, count: 51)
        for d in h.suffix(window) { for x in d.main { c[x] += 1 } }
        let order = (1...50).sorted { (a: Int, b: Int) -> Bool in
            let ca: Int = c[a], cb: Int = c[b]
            if ca != cb { return ascending ? ca < cb : ca > cb }
            return a < b
        }
        return Set(order.prefix(k))
    }

    static func overdue(_ h: [Draw], k: Int) -> Set<Int> {
        var last = [Int](repeating: -1, count: 51)
        for (i, d) in h.enumerated() { for x in d.main { last[x] = i } }
        let order = (1...50).sorted { (a: Int, b: Int) -> Bool in
            let la: Int = last[a], lb: Int = last[b]
            return la != lb ? la < lb : a < b
        }
        return Set(order.prefix(k))
    }

    static func catalog() -> [Hypothesis] {
        var hs: [Hypothesis] = []
        hs.append(Hypothesis(id: "H-freq-main", title: "Liczby główne mają nierówne prawdopodobieństwa", params: "full",
                             test: { d in let f = FrequencyAnalysis.main(d); return (f.chiSquare, f.pValue, "χ²=\(String(format: "%.1f", f.chiSquare))") },
                             proposal: "Rozważ challengera Bayesian/Frequency z dłuższym oknem."))
        hs.append(Hypothesis(id: "H-freq-euro", title: "Liczby dodatkowe (bieżący okres) mają nierówne prawdopodobieństwa", params: RuleBook.current.id,
                             test: { d in let f = FrequencyAnalysis.euro(d); return (f.chiSquare, f.pValue, "χ²=\(String(format: "%.1f", f.chiSquare)), n=\(f.drawCount)") },
                             proposal: "Rozważ challengera Bayesian dla liczb dodatkowych."))
        for w in [10, 25, 50, 100] {
            hs.append(Hypothesis(id: "H-hot-\(w)", title: "„Gorące” liczby (top 10 z ostatnich \(w)) trafiają częściej", params: "w=\(w)",
                                 test: { d in ResearchAgent.selectionTest(d, setSize: 10, minHistory: max(w, 50)) { ResearchAgent.topByCount($0, window: w, k: 10, ascending: false) } },
                                 proposal: "Rozważ challengera EWMA z półokresem ≈ \(w / 2)."))
            hs.append(Hypothesis(id: "H-cold-\(w)", title: "„Zimne” liczby (bottom 10 z ostatnich \(w)) trafiają częściej", params: "w=\(w)",
                                 test: { d in ResearchAgent.selectionTest(d, setSize: 10, minHistory: max(w, 50)) { ResearchAgent.topByCount($0, window: w, k: 10, ascending: true) } },
                                 proposal: "Hipoteza „powrotu do średniej” – rozważ challengera z ujemnym ważeniem częstości."))
        }
        hs.append(Hypothesis(id: "H-overdue", title: "Liczby najdłużej niewylosowane trafiają częściej (błąd hazardzisty)", params: "k=10",
                             test: { d in ResearchAgent.selectionTest(d, setSize: 10, minHistory: 50) { ResearchAgent.overdue($0, k: 10) } },
                             proposal: "Brak uzasadnienia teoretycznego – wynik pozytywny należy traktować jako fałszywy alarm do czasu replikacji."))
        hs.append(Hypothesis(id: "H-repeat", title: "Liczby z poprzedniego losowania powtarzają się częściej niż losowo", params: "lag=1",
                             test: { d in ResearchAgent.selectionTest(d, setSize: 5, minHistory: 10) { Set($0.last?.main ?? []) } },
                             proposal: "Rozważ challengera Co-occurrence/Markov."))
        hs.append(Hypothesis(id: "H-sum-acf", title: "Sumy kolejnych losowań są autokorelowane", params: "lag1-10",
                             test: { d in let r = RandomnessTests.ljungBox(d.map { Double($0.main.reduce(0, +)) }, maxLag: 10); return (r.q, r.p, "Q=\(String(format: "%.1f", r.q))") },
                             proposal: "Rozważ model szeregów czasowych dla sumy (filtr strukturalny w Custom Strategy)."))
        hs.append(Hypothesis(id: "H-parity", title: "Rozkład parzystych/nieparzystych odbiega od hipergeometrycznego", params: "",
                             test: { d in let c = StructureAnalysis.analyze(d).evenOdd; return (c.chiSquare, c.pValue, "χ²=\(String(format: "%.1f", c.chiSquare))") },
                             proposal: "Rozważ filtr parzystości w Custom Strategy."))
        hs.append(Hypothesis(id: "H-pairs", title: "Pary liczb współwystępują częściej niż losowo (FDR)", params: "",
                             test: { d in
                                 let r = CooccurrenceAnalysis.analyze(d)
                                 let minQ = r.topPairs.map(\.adjustedP).min() ?? 1
                                 return (Double(r.significantPairsBH), minQ, "\(r.significantPairsBH) istotnych par po FDR")
                             },
                             proposal: "Rozważ challengera Co-occurrence z silniejszym wygładzaniem."))
        return hs
    }

    public struct Output: Sendable {
        public let newExperiments: [Experiment]
        public let skipped: Int
        public let proposals: [String]
        public let log: [DecisionLogEntry]
    }

    /// Uruchamia wszystkie hipotezy, których nie testowano na obecnych danych. Każda hipoteza jest testowana na
    /// pierwszej połowie (odkrycie) i replikowana na drugiej (potwierdzenie); następnie korekta BH dla całej partii.
    public static func run(draws: [Draw], registry: ExperimentRegistry, now: Date = Date()) -> Output {
        let sorted = draws.sorted { $0.day < $1.day }
        var exps: [Experiment] = []
        var skipped = 0
        for h in catalog() {
            let fp = "\(h.id)|\(h.params)|n=\(sorted.count)"
            guard registry.shouldRun(hypothesisId: h.id, fingerprint: fp, drawCount: sorted.count) else { skipped += 1; continue }
            let full = h.test(sorted)
            let half = sorted.count / 2
            let rep: Double? = sorted.count >= 200 ? h.test(Array(sorted[half...])).1 : nil
            exps.append(Experiment(id: UUID(), hypothesisId: h.id, fingerprint: fp, title: h.title, date: now, drawCount: sorted.count,
                                   statistic: full.0, pValue: full.1, qValue: 1, replicationP: rep, status: .rejected, effect: full.2,
                                   proposal: nil))
        }
        let q = MultipleTesting.adjust(exps.map(\.pValue), method: .benjaminiHochberg)
        var proposals: [String] = []
        var log: [DecisionLogEntry] = []
        let cat = Dictionary(uniqueKeysWithValues: catalog().map { ($0.id, $0) })
        for i in exps.indices {
            exps[i].qValue = q[i]
            if q[i] < 0.05 {
                if let r = exps[i].replicationP, r < 0.05 {
                    exps[i].status = .confirmed
                    exps[i].proposal = cat[exps[i].hypothesisId]?.proposal
                    if let p = exps[i].proposal { proposals.append(p) }
                } else {
                    exps[i].status = .inconclusive
                }
            } else {
                exps[i].status = .rejected
            }
            log.append(DecisionLogEntry(kind: .experiment,
                                        message: "\(exps[i].title): \(exps[i].status.rawValue) (p=\(String(format: "%.4f", exps[i].pValue)), q=\(String(format: "%.4f", exps[i].qValue)); \(exps[i].effect))",
                                        date: now))
        }
        if exps.isEmpty { log.append(DecisionLogEntry(kind: .info, message: "Research Agent: brak nowych hipotez do testowania (wszystkie sprawdzone na obecnych danych).", date: now)) }
        return Output(newExperiments: exps, skipped: skipped, proposals: proposals, log: log)
    }
}

import Foundation

/// Statystyki prospektywne wersji modelu – liczone WYŁĄCZNIE z prognoz zapisanych przed losowaniem.
public struct ProspectiveStats: Codable, Hashable, Sendable {
    public let modelVersionId: String
    public let evaluatedDraws: Int
    public let meanMainHits: Double
    public let meanBrier: Double
    public let meanBrierUniform: Double
    public let brierSkill: Double
    /// Jednostronna wartość p (H1: lepszy od losowego).
    public let pValue: Double
    /// Kalibracja: średnie prognozowane prawdopodobieństwo liczb, które padły (losowy = 0,1).
    public let meanProbOfHits: Double?
}

public struct LearningCycleRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let number: Int
    public let startedAt: Date
    public let finishedAt: Date
    public let drawCount: Int
    public let newDraws: Int
    public let evaluatedPredictions: Int
    public let experimentsRun: Int
    public let challengersCreated: Int
    public let promotions: Int
    public let rollbacks: Int
    public let championId: String
    public let championHoldoutSkill: Double?
    public let trigger: String
}

/// Trwały stan silnika samouczącego się (pamięć długoterminowa). Serializowany do JSON
/// w magazynie aplikacji (Application Support) – przetrwa restart i aktualizację aplikacji.
public struct LearningState: Codable, Sendable {
    public var registry: ModelRegistry
    public var ledger: [PredictionRecord]
    public var evaluations: [PredictionEvaluation]
    public var experiments: ExperimentRegistry
    public var cycles: [LearningCycleRecord]
    public var decisionLog: [DecisionLogEntry]
    public var lastBacktest: BacktestReport?
    public var skillHistory: [SkillPoint]
    public var anomalies: [Anomaly]
    public var schemaVersion: Int

    public struct SkillPoint: Codable, Hashable, Sendable, Identifiable {
        public var id: String { "\(date.timeIntervalSince1970)-\(modelVersionId)" }
        public let date: Date
        public let modelVersionId: String
        public let holdoutSkill: Double
        public let prospectiveSkill: Double?
    }

    public init() {
        registry = .bootstrap()
        ledger = []; evaluations = []; experiments = ExperimentRegistry(); cycles = []; decisionLog = []
        lastBacktest = nil; skillHistory = []; anomalies = []; schemaVersion = 1
    }

    public var championGeneration: Int { registry.champion.version }
    public var lastTraining: Date? { cycles.last?.finishedAt }
}

public struct LearningEngineConfig: Codable, Hashable, Sendable {
    /// Budżet ocen kandydatów w cyklu (na rodzinę).
    public var optimizationBudget: Int
    /// Ile rodzin optymalizować w jednym cyklu (rotacyjnie) – ogranicza zużycie baterii.
    public var familiesPerCycle: Int
    /// Minimalna liczba prospektywnych losowań przed promocją challengera.
    public var minProspectiveDraws: Int
    public var alpha: Double
    public var ticketsPerPrediction: Int
    public var deep: Bool

    public init(optimizationBudget: Int = 12, familiesPerCycle: Int = 2, minProspectiveDraws: Int = 20, alpha: Double = 0.05,
                ticketsPerPrediction: Int = 5, deep: Bool = false) {
        self.optimizationBudget = optimizationBudget; self.familiesPerCycle = familiesPerCycle
        self.minProspectiveDraws = minProspectiveDraws; self.alpha = alpha; self.ticketsPerPrediction = ticketsPerPrediction; self.deep = deep
    }

    public static let deepAnalysis = LearningEngineConfig(optimizationBudget: 30, familiesPerCycle: 8, deep: true)
}

/// Orkiestrator cyklu uczenia (kroki 16.1). Funkcja czysta względem wejścia: stan + losowania → nowy stan.
/// Pobieranie danych i zapis wykonuje warstwa aplikacji.
public enum LearningEngine {
    public static let optimizableFamilies: [ModelFamily] = [.frequency, .wma, .ewma, .bayesian, .cooccurrence, .randomForest, .onlineLogistic, .neuralNet]

    public static func prospectiveStats(_ evals: [PredictionEvaluation], records: [PredictionRecord], draws: [DrawDay: Draw]) -> [String: ProspectiveStats] {
        let recById = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(grouping: evals, by: \.modelVersionId).mapValues { list in
            let diffs = list.map { $0.brierMain - $0.brierUniform }
            let mD = Descriptive.mean(diffs), sd = Descriptive.standardDeviation(diffs)
            var p = 1.0
            if list.count > 2 && sd > 1e-15 {
                let t = mD / (sd / Double(list.count).squareRoot())
                let two = SpecialFunctions.studentTTwoSidedP(t, df: Double(list.count - 1))
                p = t < 0 ? two / 2 : 1 - two / 2
            }
            let bM = Descriptive.mean(list.map(\.brierMain)), bU = Descriptive.mean(list.map(\.brierUniform))
            var probs: [Double] = []
            for e in list {
                guard let r = recById[e.predictionId], let d = draws[e.targetDay] else { continue }
                probs.append(contentsOf: d.main.map { r.distributionMain[$0 - 1] })
            }
            return ProspectiveStats(modelVersionId: list[0].modelVersionId, evaluatedDraws: list.count, meanMainHits: Descriptive.mean(list.map(\.meanMainHits)),
                                    meanBrier: bM, meanBrierUniform: bU, brierSkill: bU > 0 ? 1 - bM / bU : 0, pValue: p,
                                    meanProbOfHits: probs.isEmpty ? nil : Descriptive.mean(probs))
        }
    }

    /// Pełny cykl uczenia.
    public static func runCycle(state input: LearningState, draws: [Draw], newDrawCount: Int, config: LearningEngineConfig,
                                trigger: String, now: Date = Date(), progress: ((String) -> Void)? = nil) -> LearningState {
        var s = input
        let started = now
        let sorted = draws.sorted { $0.day < $1.day }
        let byDay = Dictionary(sorted.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        var log: [DecisionLogEntry] = []
        func note(_ k: DecisionLogEntry.Kind, _ m: String) { log.append(DecisionLogEntry(kind: k, message: m, date: now)) }

        // 1. Dane (pobrane przez aplikację)
        note(.data, "Cykl \(s.cycles.count + 1) (\(trigger)): \(sorted.count) losowań w bazie, \(newDrawCount) nowych.")

        // 2–3. Porównanie zapisanych prognoz z wynikami i ocena skuteczności
        progress?("Ocena zapisanych prognoz")
        let evaluatedIds = Set(s.evaluations.map(\.predictionId))
        var newEvals = 0
        for r in s.ledger where !evaluatedIds.contains(r.id) {
            if let d = byDay[r.targetDay], let e = PredictionLedger.evaluate(r, against: d) {
                s.evaluations.append(e); newEvals += 1
            }
        }
        let chainErrors = PredictionLedger.verify(s.ledger)
        if chainErrors.isEmpty { note(.evaluation, "Oceniono \(newEvals) prognoz. Łańcuch prognoz zweryfikowany (\(s.ledger.count) rekordów, brak modyfikacji).") }
        else { note(.warning, "UWAGA: wykryto naruszenie integralności prognoz: \(chainErrors.map(\.description).joined(separator: "; "))") }

        // 4. Analiza błędów predykcji (kalibracja prospektywna)
        let pstats = prospectiveStats(s.evaluations, records: s.ledger, draws: byDay)
        for (id, st) in pstats.sorted(by: { $0.key < $1.key }) where st.evaluatedDraws >= 5 {
            let calib = st.meanProbOfHits.map { String(format: "%.4f", $0) } ?? "–"
            note(.evaluation, "\(id): \(st.evaluatedDraws) losowań prospektywnie, Brier skill \(String(format: "%+.4f%%", st.brierSkill * 100)), " +
                 "p=\(String(format: "%.3f", st.pValue)), śr. prawd. trafionych liczb \(calib) (losowy 0,1000).")
        }

        // 5. Aktualizacja bazy wiedzy: anomalie statystyczne
        progress?("Testy losowości")
        let rnd = RandomnessTests.run(sorted)
        s.anomalies = rnd.anomalies
        note(.info, rnd.conclusion)

        // Research Agent
        progress?("Research Agent – eksperymenty")
        let ra = ResearchAgent.run(draws: sorted, registry: s.experiments, now: now)
        for e in ra.newExperiments { s.experiments.add(e) }
        log.append(contentsOf: ra.log)

        // 6–8. Ponowne trenowanie / optymalizacja i test na niezależnych danych
        let split = ChronologicalSplit.standard(count: sorted.count)
        var challengersCreated = 0
        if sorted.count >= 200 {
            let start = (s.cycles.count * config.familiesPerCycle) % optimizableFamilies.count
            let families = (0..<min(config.familiesPerCycle, optimizableFamilies.count)).map { optimizableFamilies[(start + $0) % optimizableFamilies.count] }
            for (fi, fam) in families.enumerated() {
                if Task.isCancelled { break }
                progress?("Optymalizacja: \(fam.displayName)")
                let base = s.registry.versions.filter { $0.family == fam && $0.status != .retired }.max { $0.version < $1.version }?.config
                    ?? ModelFactory.defaultConfigs().first { $0.family == fam }!
                let method: HyperparameterOptimizer.Method = (s.cycles.count + fi) % 2 == 0 ? .genetic : .randomSearch
                let heavy = fam.isHeavy
                let res = HyperparameterOptimizer.optimize(family: fam, base: base, draws: sorted, split: split, method: method,
                                                           budget: heavy ? max(3, config.optimizationBudget / 3) : config.optimizationBudget,
                                                           seed: UInt64(sorted.count * 31 + fi), refitEvery: heavy ? 10 : 3)
                guard let best = res.best else { continue }
                note(.training, "\(fam.displayName): \(res.method), \(res.evaluated.count) konfiguracji; najlepsza walidacja skill " +
                     String(format: "%+.4f%%", best.validationSkill * 100) + ", test niezależny " +
                     (res.holdoutSkill.map { String(format: "%+.4f%% (p=%.3f)", $0 * 100, res.holdoutP ?? 1) } ?? "–") + ".")
                if res.overfitDetected {
                    note(.rejection, "\(fam.displayName): wykryto przeuczenie (luka walidacja–test \(String(format: "%.4f", res.overfitGap ?? 0))) – konfiguracja odrzucona.")
                    continue
                }
                if best.config != base, let hs = res.holdoutSkill, hs > 0 {
                    let parent = s.registry.versions.first { $0.config == base }?.id
                    let v = s.registry.register(config: best.config, parentId: parent, origin: "optymalizacja \(res.method), cykl \(s.cycles.count + 1)",
                                                status: .challenger, now: now)
                    s.registry.setValidation(v.id, ValidationSummary(validationBrierSkill: best.validationSkill, holdoutBrierSkill: hs,
                                                                     holdoutPValue: res.holdoutP ?? 1, holdoutDraws: res.holdoutDraws,
                                                                     overfitGap: res.overfitGap ?? 0, evaluatedAt: now))
                    challengersCreated += 1
                    note(.training, "Nowy challenger \(v.label) (\(v.config.fingerprint)). Wymaga \(config.minProspectiveDraws) losowań oceny prospektywnej przed ewentualną promocją.")
                } else {
                    note(.rejection, "\(fam.displayName): brak konfiguracji lepszej od losowej na zbiorze testowym – bez zmian.")
                }
            }
        } else {
            note(.info, "Za mało danych (\(sorted.count) < 200) na optymalizację z niezależnym zbiorem testowym.")
        }

        // 9. Champion–Challenger + ranking + rollback
        progress?("Champion–Challenger")
        var promotions = 0, rollbacks = 0
        let champion = s.registry.champion
        let challengerIds = s.registry.challengers.map(\.id)
        let eligible = challengerIds.compactMap { id -> (String, ProspectiveStats)? in
            guard let st = pstats[id], st.evaluatedDraws >= config.minProspectiveDraws else { return nil }
            return (id, st)
        }
        if !eligible.isEmpty {
            let holm = MultipleTesting.adjust(eligible.map(\.1.pValue), method: .holm)
            let champSkill = pstats[champion.id]?.brierSkill ?? 0
            let winners = eligible.indices.filter { holm[$0] < config.alpha && eligible[$0].1.brierSkill > champSkill }
                .sorted { eligible[$0].1.brierSkill > eligible[$1].1.brierSkill }
            for (i, e) in eligible.enumerated() where !winners.contains(i) {
                if e.1.brierSkill <= 0 {
                    s.registry.setStatus(e.0, .retired, now: now)
                    note(.rejection, "Challenger \(e.0) wycofany: brak przewagi prospektywnej (skill \(String(format: "%+.4f%%", e.1.brierSkill * 100)), p Holma \(String(format: "%.3f", holm[i]))).")
                }
            }
            if let w = winners.first {
                s.registry.setStatus(eligible[w].0, .champion, now: now)
                promotions += 1
                note(.promotion, "PROMOCJA: \(eligible[w].0) zastępuje \(champion.id) – istotna przewaga prospektywna (p Holma \(String(format: "%.4f", holm[w]))).")
            }
        }
        // Rollback: mistrz (nie-losowy), który prospektywnie jest gorszy od losowego, jest wycofywany.
        let currentChampion = s.registry.champion
        if currentChampion.family != .uniform, let st = pstats[currentChampion.id], st.evaluatedDraws >= config.minProspectiveDraws,
           st.brierSkill < 0 {
            let uniformId = s.registry.versions.first { $0.family == .uniform }!.id
            s.registry.setStatus(currentChampion.id, .active, now: now)
            s.registry.setStatus(uniformId, .champion, now: now)
            rollbacks += 1
            note(.rollback, "ROLLBACK: \(currentChampion.id) pogorszył wyniki (skill \(String(format: "%+.4f%%", st.brierSkill * 100))) – przywrócono generator losowy.")
        }

        // Backtest porównawczy wszystkich aktywnych wersji (ranking poza zbiorem treningowym)
        progress?("Backtesting rankingowy")
        let versions = s.registry.evaluable.filter { !$0.config.family.isHeavy || config.deep }
        let bcfg = BacktestConfig(range: split.holdout, ticketsPerDraw: 10, randomRepetitions: config.deep ? 300 : 100,
                                  minHistory: 100, refitEvery: config.deep ? 1 : 3, seed: UInt64(sorted.count))
        let report = Backtester.compare(models: versions.map { ModelFactory.make($0.config) }, draws: sorted, config: bcfg, alpha: config.alpha)
        s.lastBacktest = report
        for r in report.results {
            if let v = versions.first(where: { $0.config.fingerprint == r.fingerprint }) {
                s.skillHistory.append(.init(date: now, modelVersionId: v.id, holdoutSkill: r.brierSkill, prospectiveSkill: pstats[v.id]?.brierSkill))
            }
        }
        note(.evaluation, report.verdict)

        // 10. Nowe eksperymentalne prognozy na najbliższe losowanie (zapis przed losowaniem)
        progress?("Prognozy na kolejne losowanie")
        let nextDraw = DrawSchedule.nextDraw(after: now)
        let targetDay = DrawDay(date: nextDraw, timeZone: DrawSchedule.timeZone)
        let existing = Set(s.ledger.filter { $0.targetDay == targetDay }.map(\.modelVersionId))
        var rng = Xoshiro256()
        var created = 0
        for v in s.registry.evaluable where !existing.contains(v.id) {
            let model = ModelFactory.make(v.config)
            let rules = RuleBook.rules(for: targetDay) ?? RuleBook.current
            let dist = model.distribution(history: sorted, rules: rules)
            let tickets = model.tickets(count: config.ticketsPerPrediction, distribution: dist, rules: rules, using: &rng)
            if let rec = try? PredictionLedger.append(to: s.ledger, targetDay: targetDay, modelVersionId: v.id, config: v.config,
                                                      tickets: tickets, distribution: dist, origin: "auto", now: now) {
                s.ledger.append(rec); created += 1
            }
        }
        note(.info, "Zapisano \(created) prognoz na losowanie \(targetDay) (łańcuch SHA-256).")

        let rec = LearningCycleRecord(id: UUID(), number: s.cycles.count + 1, startedAt: started, finishedAt: Date(), drawCount: sorted.count,
                                      newDraws: newDrawCount, evaluatedPredictions: newEvals, experimentsRun: ra.newExperiments.count,
                                      challengersCreated: challengersCreated, promotions: promotions, rollbacks: rollbacks,
                                      championId: s.registry.champion.id, championHoldoutSkill: report.results.first { $0.fingerprint == s.registry.champion.config.fingerprint }?.brierSkill,
                                      trigger: trigger)
        s.cycles.append(rec)
        s.decisionLog.append(contentsOf: log)
        if s.decisionLog.count > 5000 { s.decisionLog.removeFirst(s.decisionLog.count - 5000) }
        return s
    }
}

public extension ModelFamily {
    /// Modele kosztowne obliczeniowo – w zwykłym cyklu oceniane rzadziej (oszczędzanie baterii).
    var isHeavy: Bool { self == .randomForest || self == .neuralNet || self == .onlineLogistic }
}

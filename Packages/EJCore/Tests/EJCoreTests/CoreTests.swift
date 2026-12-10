import XCTest
@testable import EJCore

final class MathTests: XCTestCase {
    func testChoose() {
        XCTAssertEqual(Combinatorics.choose(50, 5), 2_118_760)
        XCTAssertEqual(Combinatorics.choose(12, 2), 66)
        XCTAssertEqual(RuleBook.era3.combinations, 139_838_160)
        XCTAssertEqual(RuleBook.era2.combinations, 95_344_200)
        XCTAssertEqual(RuleBook.era1.combinations, 59_325_280)
    }

    func testSpecialFunctionsAgainstSciPyReference() {
        // Wartości referencyjne z scipy.stats (analytics/tests/test_special_functions.py)
        XCTAssertEqual(SpecialFunctions.chiSquareSF(49, df: 49), 0.473128, accuracy: 1e-5)
        XCTAssertEqual(SpecialFunctions.chiSquareSF(70, df: 49), 0.026055, accuracy: 1e-5)
        XCTAssertEqual(SpecialFunctions.normalCDF(1.96), 0.975002, accuracy: 1e-5)
        XCTAssertEqual(SpecialFunctions.normalQuantile(0.975), 1.959964, accuracy: 1e-5)
        XCTAssertEqual(SpecialFunctions.studentTTwoSidedP(2.0, df: 10), 0.073388, accuracy: 1e-5)
        XCTAssertEqual(SpecialFunctions.lnGamma(10), log(362_880), accuracy: 1e-9)
    }

    func testHypergeometricSumsToOne() {
        let s = (0...5).reduce(0.0) { $0 + Combinatorics.hypergeometric(k: $1, N: 50, K: 5, n: 5) }
        XCTAssertEqual(s, 1, accuracy: 1e-12)
    }

    func testMultipleTesting() {
        let p = [0.01, 0.04, 0.03, 0.005]
        for (a, b) in zip(MultipleTesting.adjust(p, method: .bonferroni), [0.04, 0.16, 0.12, 0.02]) { XCTAssertEqual(a, b, accuracy: 1e-12) }
        let holm = MultipleTesting.adjust(p, method: .holm)
        XCTAssertEqual(holm[3], 0.02, accuracy: 1e-12)
        XCTAssertEqual(holm[0], 0.03, accuracy: 1e-12)
        XCTAssertEqual(holm[2], 0.06, accuracy: 1e-12)
        XCTAssertEqual(holm[1], 0.06, accuracy: 1e-12)
        let bh = MultipleTesting.adjust(p, method: .benjaminiHochberg)
        XCTAssertEqual(bh[1], 0.04, accuracy: 1e-12)
        XCTAssertEqual(bh[3], 0.02, accuracy: 1e-12)
    }

    func testSHA256Vectors() {
        XCTAssertEqual(SHA256.hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256.hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256.hex(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    func testSamplingProducesValidSubsets() {
        var rng = Xoshiro256(seed: 3)
        for _ in 0..<1000 {
            let s = Sampling.uniformSubset(k: 5, of: 50, using: &rng)
            XCTAssertEqual(Set(s).count, 5)
            XCTAssertTrue(s.allSatisfy { (1...50).contains($0) })
            let w = Sampling.weightedSubset(k: 5, weights: (1...50).map(Double.init), excluded: [1, 2], forced: [50], using: &rng)!
            XCTAssertTrue(w.contains(50)); XCTAssertFalse(w.contains(1)); XCTAssertEqual(Set(w).count, 5)
        }
    }

    func testInclusionNormalization() {
        let p = Inclusion.normalize([100] + [Double](repeating: 1, count: 49), k: 5)
        XCTAssertEqual(p.reduce(0, +), 5, accuracy: 1e-9)
        XCTAssertEqual(p[0], 1, accuracy: 1e-12)
        XCTAssertTrue(p.allSatisfy { $0 <= 1 + 1e-12 })
    }
}

final class DataTests: XCTestCase {
    func testRuleEras() {
        XCTAssertEqual(RuleBook.rules(for: DrawDay("2012-03-23")!)?.euroMax, 8)
        XCTAssertEqual(RuleBook.rules(for: DrawDay("2014-10-10")!)?.euroMax, 10)
        XCTAssertEqual(RuleBook.rules(for: DrawDay("2022-03-24")!)?.euroMax, 10)
        XCTAssertEqual(RuleBook.rules(for: DrawDay("2022-03-25")!)?.euroMax, 12)
        XCTAssertNil(RuleBook.rules(for: DrawDay("2011-01-01")!))
        XCTAssertEqual(DrawDay("2012-03-23")!.weekday, 6) // piątek
    }

    func testValidationRejectsBadDraws() {
        let today = Synthetic.farFuture
        let ok = Draw(day: DrawDay("2026-12-08")!, main: [1, 4, 17, 24, 47], euro: [7, 8], source: "t")
        XCTAssertTrue(DrawValidator.validate(ok, today: today).isEmpty)
        let euroOld = Draw(day: DrawDay("2013-01-04")!, main: [1, 2, 3, 4, 5], euro: [9, 10], source: "t")
        XCTAssertTrue(DrawValidator.validate(euroOld, today: today).contains(.euroOutOfRange(9, max: 8)))
        let dup = Draw(day: DrawDay("2026-12-08")!, main: [1, 1, 2, 3, 4], euro: [1, 2], source: "t")
        XCTAssertTrue(DrawValidator.validate(dup, today: today).contains(.duplicateMain))
        let future = Draw(day: DrawDay("2030-01-04")!, main: [1, 2, 3, 4, 5], euro: [1, 2], source: "t")
        XCTAssertTrue(DrawValidator.validate(future, today: DrawDay("2026-12-10")!).contains(.inFuture(DrawDay("2030-01-04")!)))
    }

    func testMergeDeduplicatesAndFlagsConflicts() {
        let a = Draw(day: DrawDay("2026-12-08")!, main: [1, 4, 17, 24, 47], euro: [7, 8], source: "a")
        let same = Draw(day: DrawDay("2026-12-08")!, drawNumber: 728, main: [47, 24, 17, 4, 1], euro: [8, 7], source: "b")
        let conflict = Draw(day: DrawDay("2026-12-08")!, main: [2, 4, 17, 24, 47], euro: [7, 8], source: "c")
        let r = DrawMerger.merge(existing: [a], incoming: [same, conflict], today: Synthetic.farFuture)
        XCTAssertEqual(r.merged.count, 1)
        XCTAssertEqual(r.updated.first?.drawNumber, 728)
        XCTAssertEqual(r.conflicts.count, 0) // drugi rekord z tego samego dnia w partii jest pomijany
        let r2 = DrawMerger.merge(existing: [a], incoming: [conflict], today: Synthetic.farFuture)
        XCTAssertEqual(r2.conflicts.count, 1)
        XCTAssertEqual(r2.merged.first?.main, [1, 4, 17, 24, 47])
    }

    func testMissingDays() {
        var draws = Synthetic.draws(count: 30, start: DrawDay("2023-01-03")!)
        let removed = draws.remove(at: 10)
        let missing = DrawMerger.missingDays(in: draws, upTo: draws.last!.day)
        XCTAssertEqual(missing, [removed.day])
    }

    func testCSVRoundTrip() throws {
        let draws = Synthetic.draws(count: 50)
        let csv = DrawCodec.exportCSV(draws)
        let back = DrawCodec.importCSV(csv)
        XCTAssertTrue(back.errors.isEmpty)
        XCTAssertEqual(back.draws.map(\.main), draws.map(\.main))
        XCTAssertEqual(back.draws.map(\.euro), draws.map(\.euro))
        let json = try DrawCodec.exportJSON(draws)
        XCTAssertEqual(try DrawCodec.importJSON(json).map(\.day), draws.map(\.day))
    }

    func testLottoParserTolerantSchema() throws {
        let json = """
        {"totalRows": 1, "items": [{"drawSystemId": 728, "drawDate": "2026-12-08T20:15:00Z", "gameType": "EuroJackpot",
          "results": [{"drawDate": "2026-12-08T20:15:00Z", "drawSystemId": 728, "gameType": "EuroJackpot",
                       "resultsJson": [47, 1, 24, 4, 17], "specialResults": [8, 7]}]}]}
        """
        let draws = try LottoPLParser.parse(Data(json.utf8))
        XCTAssertEqual(draws.count, 1)
        XCTAssertEqual(draws[0].main, [1, 4, 17, 24, 47])
        XCTAssertEqual(draws[0].euro, [7, 8])
        XCTAssertEqual(draws[0].drawNumber, 728)
        XCTAssertEqual(draws[0].day.iso, "2026-12-08")
    }

    func testNextDrawSchedule() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = DrawSchedule.timeZone
        let wed = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!
        let next = DrawSchedule.nextDraw(after: wed)
        XCTAssertEqual(cal.component(.weekday, from: next), 6)
        XCTAssertEqual(cal.component(.hour, from: next), 21)
    }
}

final class StatsTests: XCTestCase {
    let draws = Synthetic.draws(count: 900, seed: 11)

    func testFrequencyCountsAndChiSquare() {
        let f = FrequencyAnalysis.main(draws)
        XCTAssertEqual(f.numbers.reduce(0) { $0 + $1.count }, 900 * 5)
        XCTAssertEqual(f.numbers[0].expected, 90, accuracy: 1e-9)
        XCTAssertGreaterThan(f.pValue, 0.001) // uczciwy generator
        let e = FrequencyAnalysis.euro(draws, ruleSet: RuleBook.era2)
        XCTAssertTrue(e.numbers.count == 10)
    }

    func testStructureSumDistribution() {
        XCTAssertEqual(StructureAnalysis.sumDistribution.reduce(0, +), 1, accuracy: 1e-9)
        let mean = StructureAnalysis.sumDistribution.enumerated().reduce(0.0) { $0 + Double($1.offset) * $1.element }
        XCTAssertEqual(mean, 127.5, accuracy: 1e-9)
        let r = StructureAnalysis.analyze(draws)
        XCTAssertEqual(r.drawCount, 900)
        XCTAssertEqual(r.meanSum, 127.5, accuracy: 3)
    }

    func testRandomnessReportOnFairDataHasFewAnomalies() {
        let r = RandomnessTests.run(draws)
        XCTAssertGreaterThan(r.tests.count, 100)
        XCTAssertLessThanOrEqual(r.anomalies.count, 2)
    }

    func testCooccurrence() {
        let r = CooccurrenceAnalysis.analyze(draws)
        XCTAssertEqual(r.matrix[1][2], r.matrix[2][1])
        var totalPairs = 0
        for i in 1..<50 { for j in (i + 1)...50 { totalPairs += r.matrix[i][j] } }
        XCTAssertEqual(totalPairs, 900 * 10)
    }

    func testPrizeTiers() {
        let tiers = PrizeTiers.tiers()
        XCTAssertEqual(tiers.count, 12)
        XCTAssertEqual(tiers[0].odds, 139_838_160, accuracy: 1)
        XCTAssertEqual(PrizeTiers.expectedMainHits(), 0.5, accuracy: 1e-12)
    }
}

final class ModelTests: XCTestCase {
    let draws = Synthetic.draws(count: 400, seed: 5)

    func testAllModelsProduceValidDistributions() {
        for c in ModelFactory.defaultConfigs() {
            let d = ModelFactory.make(c).distribution(history: draws, rules: RuleBook.current)
            XCTAssertEqual(d.main.count, 50, c.fingerprint)
            XCTAssertEqual(d.euro.count, 12, c.fingerprint)
            XCTAssertEqual(d.main.reduce(0, +), 5, accuracy: 1e-6, c.fingerprint)
            XCTAssertEqual(d.euro.reduce(0, +), 2, accuracy: 1e-6, c.fingerprint)
            XCTAssertTrue(d.main.allSatisfy { $0 >= 0 && $0 <= 1 + 1e-9 }, c.fingerprint)
        }
    }

    func testBayesianCollapsesToUniformWithoutHeterogeneity() {
        let (p, _) = BayesianModel.posterior(draws.map(\.main), poolSize: 50, picks: 5, minStrength: 50)
        XCTAssertTrue(p.allSatisfy { abs($0 - 0.1) < 0.03 })
    }

    func testNoLeakageFeatureBuilder() {
        let sets = draws.map(\.main)
        let fb = FeatureBuilder(sets: sets, poolSize: 50, picks: 5)
        // cechy dla t nie zależą od losowania t ani późniejszych
        var mutated = sets
        mutated[200] = [1, 2, 3, 4, 5]
        let fb2 = FeatureBuilder(sets: mutated, poolSize: 50, picks: 5)
        for x in 1...50 { XCTAssertEqual(fb.features(number: x, t: 200), fb2.features(number: x, t: 200)) }
    }

    func testGeneratorRespectsConstraints() throws {
        var rng = Xoshiro256(seed: 9)
        let req = GenerationRequest(mode: .statistical, count: 10, excludedMain: [1, 2, 3], lockedMain: [50], excludedEuro: [12], lockedEuro: [1])
        let out = try TicketGenerator.generate(req, history: draws, using: &rng)
        XCTAssertEqual(out.count, 10)
        XCTAssertEqual(Set(out.map(\.ticket)).count, 10)
        for g in out {
            XCTAssertTrue(g.ticket.isValid())
            XCTAssertTrue(g.ticket.main.contains(50)); XCTAssertTrue(g.ticket.euro.contains(1))
            XCTAssertFalse(g.ticket.main.contains(1)); XCTAssertFalse(g.ticket.euro.contains(12))
            XCTAssertEqual(g.jackpotProbability, 1 / 139_838_160, accuracy: 1e-15)
        }
        XCTAssertThrowsError(try TicketGenerator.generate(GenerationRequest(mode: .random, count: 11), history: draws, using: &rng))
        XCTAssertThrowsError(try TicketGenerator.generate(GenerationRequest(mode: .random, lockedMain: [1, 2, 3, 4, 5, 6]), history: draws, using: &rng))
    }

    func testCustomStrategyFilter() throws {
        var rng = Xoshiro256(seed: 1)
        let strat = CustomStrategy(evenCountRange: 2...3, lowCountRange: 2...3, sumRange: 100...160, allowConsecutive: false)
        let out = try TicketGenerator.generate(GenerationRequest(mode: .custom, count: 5, custom: strat), history: draws, using: &rng)
        XCTAssertTrue(out.allSatisfy { strat.accepts($0.ticket) })
    }
}

final class BacktestTests: XCTestCase {
    let draws = Synthetic.draws(count: 400, seed: 21)

    func testUniformBacktestMatchesTheory() {
        let cfg = BacktestConfig(testDraws: 200, ticketsPerDraw: 10, randomRepetitions: 50)
        let r = Backtester.evaluate(model: UniformModel(), draws: draws, config: cfg)
        XCTAssertEqual(r.testedDraws, 200)
        XCTAssertEqual(r.meanMainHits, 0.5, accuracy: 0.08)
        XCTAssertEqual(r.brierSkill, 0, accuracy: 1e-12)
        XCTAssertEqual(r.mainHitDistribution.reduce(0, +), 2000)
    }

    func testNoModelBeatsRandomOnFairData() {
        let cfg = BacktestConfig(testDraws: 150, ticketsPerDraw: 5, randomRepetitions: 30, refitEvery: 5)
        let models: [PredictiveModel] = [UniformModel(), FrequencyModel(), EWMAModel(), BayesianModel(), CooccurrenceModel()]
        let report = Backtester.compare(models: models, draws: draws, config: cfg)
        XCTAssertFalse(report.anyModelBeatsRandom)
        XCTAssertEqual(report.recommendedFamily, .uniform)
    }

    func testWalkForwardUsesOnlyPastData() {
        /// Model-szpieg zapisuje długość historii przy każdym wywołaniu.
        final class Spy: PredictiveModel, @unchecked Sendable {
            let config = ModelConfig(family: .frequency, params: ["spy": 1])
            var historyLengths: [Int] = []
            func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
                historyLengths.append(history.count)
                return .uniform(rules)
            }
        }
        let spy = Spy()
        let cfg = BacktestConfig(testDraws: 50, randomRepetitions: 0)
        _ = Backtester.evaluate(model: spy, draws: draws, config: cfg)
        // Dla celu o indeksie t model widzi dokładnie t wcześniejszych losowań (indeksy 0..<t).
        XCTAssertEqual(spy.historyLengths, Array(Backtester.targetRange(count: draws.count, config: cfg)))
    }
}

final class LearningTests: XCTestCase {
    func testLedgerDetectsTampering() throws {
        let now = PredictionLedger.drawTime(DrawDay("2026-12-11")!).addingTimeInterval(-3600)
        var chain: [PredictionRecord] = []
        for _ in 0..<3 {
            chain.append(try PredictionLedger.append(to: chain, targetDay: DrawDay("2026-12-11")!, modelVersionId: "uniform-v1",
                                                     config: UniformModel().config, tickets: [Ticket(main: [1, 2, 3, 4, 5], euro: [1, 2])],
                                                     distribution: .uniform(RuleBook.current), origin: "test", now: now))
        }
        XCTAssertTrue(PredictionLedger.verify(chain).isEmpty)
        let r = chain[1]
        let forged = PredictionRecord(id: r.id, sequence: r.sequence, createdAt: r.createdAt, targetDay: r.targetDay, modelVersionId: r.modelVersionId,
                                      modelFingerprint: r.modelFingerprint, family: r.family, tickets: [Ticket(main: [6, 7, 8, 9, 10], euro: [3, 4])],
                                      distributionMain: r.distributionMain, distributionEuro: r.distributionEuro, origin: r.origin,
                                      previousHash: r.previousHash, hash: r.hash)
        chain[1] = forged
        XCTAssertTrue(PredictionLedger.verify(chain).contains(.hashMismatch(sequence: 2)))
        XCTAssertThrowsError(try PredictionLedger.append(to: [], targetDay: DrawDay("2026-12-08")!, modelVersionId: "x", config: UniformModel().config,
                                                         tickets: [], distribution: .uniform(RuleBook.current), origin: "t", now: now))
    }

    func testRegistryVersioning() {
        var reg = ModelRegistry.bootstrap()
        XCTAssertEqual(reg.champion.family, .uniform)
        let c = ModelConfig(family: .ewma, params: ["halfLife": 10, "alpha": 5, "shrink": 1])
        let v = reg.register(config: c, parentId: "ewma-v1", origin: "test", status: .challenger)
        XCTAssertEqual(v.version, 2)
        XCTAssertEqual(reg.register(config: c, parentId: nil, origin: "dup", status: .challenger).id, v.id)
        reg.setEnabled(reg.champion.id, false)
        XCTAssertTrue(reg.champion.enabled) // modelu referencyjnego nie da się wyłączyć
    }

    func testResearchAgentAvoidsRepeats() {
        let draws = Synthetic.draws(count: 300, seed: 2)
        let out = ResearchAgent.run(draws: draws, registry: ExperimentRegistry())
        XCTAssertFalse(out.newExperiments.isEmpty)
        var reg = ExperimentRegistry()
        out.newExperiments.forEach { reg.add($0) }
        let again = ResearchAgent.run(draws: draws, registry: reg)
        XCTAssertTrue(again.newExperiments.isEmpty)
        XCTAssertTrue(out.newExperiments.filter { $0.status == .confirmed }.count <= 1)
    }

    func testLearningCycleEndToEnd() {
        let draws = Synthetic.draws(count: 260, seed: 8)
        let now = PredictionLedger.drawTime(draws.last!.day).addingTimeInterval(3600 * 24)
        let cfg = LearningEngineConfig(optimizationBudget: 3, familiesPerCycle: 1, minProspectiveDraws: 20, ticketsPerPrediction: 2)
        let s = LearningEngine.runCycle(state: LearningState(), draws: draws, newDrawCount: 260, config: cfg, trigger: "test", now: now)
        XCTAssertEqual(s.cycles.count, 1)
        XCTAssertFalse(s.ledger.isEmpty)
        XCTAssertTrue(PredictionLedger.verify(s.ledger).isEmpty)
        XCTAssertNotNil(s.lastBacktest)
        XCTAssertEqual(s.registry.champion.family, .uniform)
    }

    func testBudget() {
        let now = Date()
        let s = BudgetCalculator.summarize(bets: [BetEntry(date: now, lines: 2, costPerLine: 12.5)], wins: [WinEntry(date: now, amount: 10)],
                                           monthlyLimit: 20, now: now)
        XCTAssertEqual(s.totalSpent, 25)
        XCTAssertEqual(s.roi!, -0.6, accuracy: 1e-12)
        XCTAssertTrue(s.limitExceeded)
    }
}

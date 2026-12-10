import SwiftUI
import Charts
import EJCore

@MainActor
@Observable
final class BacktestViewModel {
    var testDraws = 200
    var ticketsPerDraw = 10
    var repetitions = 200
    var includeHeavy = false
    private(set) var running = false
    private(set) var report: BacktestReport?
    private var task: Task<Void, Never>?

    func run(model: AppModel) {
        guard !running else { return }
        running = true
        let versions = model.learning.registry.evaluable.filter { includeHeavy || !$0.family.isHeavy }
        let models = versions.map { ModelFactory.make($0.config) }
        let cfg = BacktestConfig(testDraws: testDraws, ticketsPerDraw: ticketsPerDraw, randomRepetitions: repetitions,
                                 refitEvery: includeHeavy ? 5 : 1)
        let draws = model.draws
        task = Task {
            let r = await Backtester.compareConcurrently(models: models, draws: draws, config: cfg)
            if !Task.isCancelled {
                report = r
                model.recordBacktest(r)
            }
            running = false
        }
    }

    func cancel() { task?.cancel(); running = false }
}

struct BacktestView: View {
    @Environment(AppModel.self) private var model
    @State private var vm = BacktestViewModel()
    @State private var showMonteCarlo = false

    private var report: BacktestReport? { vm.report ?? model.learning.lastBacktest }

    var body: some View {
        List {
            Section {
                Stepper(L("backtest.testDraws", vm.testDraws), value: $vm.testDraws, in: 50...800, step: 50)
                Stepper(L("backtest.tickets", vm.ticketsPerDraw), value: $vm.ticketsPerDraw, in: 1...20)
                Stepper(L("backtest.repetitions", vm.repetitions), value: $vm.repetitions, in: 50...1000, step: 50)
                Toggle(L("backtest.includeHeavy"), isOn: $vm.includeHeavy)
                if vm.running {
                    HStack { ProgressView(); Text(L("backtest.running")); Spacer(); Button(L("common.cancel")) { vm.cancel() } }
                } else {
                    Button { vm.run(model: model) } label: { Label(L("backtest.run"), systemImage: "play.fill") }
                        .disabled(model.draws.count < 150)
                        .accessibilityIdentifier("backtest-run")
                }
            } header: { Text(L("backtest.config")) } footer: { Text(L("backtest.methodNote")) }

            if let r = report {
                Section {
                    VerdictBanner(text: r.verdict, positive: r.anyModelBeatsRandom)
                    Text(L("backtest.default", r.recommendedFamily.displayName)).font(.callout.bold())
                }
                Section(L("backtest.ranking")) {
                    ForEach(Array(r.ranking.enumerated()), id: \.element.id) { i, res in
                        NavigationLink { BacktestDetailView(result: res) } label: { BacktestRow(rank: i + 1, result: res) }
                    }
                }
                Section(L("backtest.hitsChart")) {
                    Chart {
                        ForEach(r.results) { res in
                            BarMark(x: .value("Model", res.family.displayName), y: .value("Trafienia", res.meanMainHits))
                                .foregroundStyle(res.family == .uniform ? Theme.gold : Theme.navy)
                            RuleMark(x: .value("Model", res.family.displayName),
                                     yStart: .value("CI", res.meanMainHitsCI.lower), yEnd: .value("CI", res.meanMainHitsCI.upper))
                                .foregroundStyle(.gray)
                        }
                        RuleMark(y: .value("Losowy", 0.5)).foregroundStyle(Theme.gold).lineStyle(StrokeStyle(dash: [4]))
                    }
                    .chartXAxis { AxisMarks { _ in AxisValueLabel(orientation: .verticalReversed) } }
                    .frame(height: 220)
                }
            }
            Section {
                Button { showMonteCarlo = true } label: { Label(L("montecarlo.title"), systemImage: "dice") }
            }
        }
        .navigationTitle(L("tab.backtest"))
        .sheet(isPresented: $showMonteCarlo) { NavigationStack { MonteCarloView() } }
    }
}

struct BacktestRow: View {
    let rank: Int
    let result: ModelBacktestResult
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(rank). \(result.family.displayName)").font(.subheadline.bold())
                Spacer()
                if result.significance.significant { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            Text(L("backtest.rowSummary", result.meanMainHits, result.expectedMainHits, result.brierSkill * 100, Fmt.p(result.significance.holmP)))
                .font(Theme.monoSmall).foregroundStyle(.secondary)
        }
    }
}

struct BacktestDetailView: View {
    let result: ModelBacktestResult

    var body: some View {
        List {
            Section(L("backtest.summary")) {
                row(L("backtest.tested"), "\(result.testedDraws) × \(result.ticketsPerDraw)")
                if let a = result.firstDay, let b = result.lastDay { row(L("backtest.period"), "\(a) – \(b)") }
                row(L("backtest.meanHits"), "\(Fmt.num(result.meanMainHits)) [\(Fmt.num(result.meanMainHitsCI.lower)); \(Fmt.num(result.meanMainHitsCI.upper))]")
                row(L("backtest.expected"), Fmt.num(result.expectedMainHits))
                row(L("backtest.diff"), String(format: "%+.4f", result.differenceVsRandom))
                row(L("backtest.randomNull"), "\(Fmt.num(result.randomNullMean)) ± \(Fmt.num(result.randomNullSD, digits: 4)) [\(Fmt.num(result.randomNull95.lower)); \(Fmt.num(result.randomNull95.upper))]")
                row(L("backtest.euroHits"), Fmt.num(result.meanEuroHits))
                row("Brier (model)", Fmt.num(result.brierMain, digits: 6))
                row("Brier (losowy)", Fmt.num(result.brierUniform, digits: 6))
                row("Brier skill", Fmt.signedPct(result.brierSkill, digits: 4))
                row(L("backtest.brierDiffCI"), String(format: "[%.2e; %.2e]", result.brierDiffCI.lower, result.brierDiffCI.upper))
            }
            Section(L("backtest.significance")) {
                row(L("backtest.pBrier"), Fmt.p(result.significance.brierPValue))
                row(L("backtest.pHits"), Fmt.p(result.significance.hitsEmpiricalP))
                row(L("backtest.pHolm"), Fmt.p(result.significance.holmP))
                row(L("backtest.verdict"), result.significance.significant ? L("backtest.significant") : L("backtest.notSignificant"))
            }
            Section(L("backtest.hitDistribution")) {
                Chart {
                    ForEach(0..<result.mainHitDistribution.count, id: \.self) { k in
                        BarMark(x: .value("Trafienia", "\(k)"), y: .value("Zestawy", result.mainHitDistribution[k])).foregroundStyle(Theme.navy)
                    }
                }
                .frame(height: 160)
                let prizes = result.tierCounts.dropFirst().reduce(0, +)
                Text(L("backtest.prizes", prizes)).font(.caption)
            }
            Section(L("backtest.cumulative")) {
                Chart {
                    ForEach(Array(result.cumulativeHits.enumerated()), id: \.offset) { i, v in
                        LineMark(x: .value("Krok", i), y: .value("Średnia", v)).foregroundStyle(Theme.navy)
                    }
                    RuleMark(y: .value("Losowy", result.cumulativeRandomExpectation)).foregroundStyle(Theme.gold).lineStyle(StrokeStyle(dash: [4]))
                }
                .frame(height: 160)
            }
            Section(L("models.limitations")) { Text(result.family.limitations).font(.caption) }
        }
        .navigationTitle(result.family.displayName)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).font(.callout); Spacer(); Text(v).font(Theme.monoSmall).multilineTextAlignment(.trailing) }
    }
}

struct MonteCarloView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var simulations = 100_000
    @State private var running = false
    @State private var report: MonteCarloReport?
    @State private var task: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                Picker(L("montecarlo.simulations"), selection: $simulations) {
                    ForEach(MonteCarloConfig.presets, id: \.self) { Text("\($0.formatted())").tag($0) }
                }
                .pickerStyle(.segmented)
                if simulations >= 1_000_000 { Text(L("montecarlo.batteryNote")).font(.caption).foregroundStyle(.orange) }
                if running {
                    HStack { ProgressView(); Text(L("montecarlo.running")); Spacer(); Button(L("common.cancel")) { task?.cancel(); running = false } }
                } else {
                    Button { run() } label: { Label(L("montecarlo.run"), systemImage: "play.fill") }
                }
            } footer: { Text(L("montecarlo.note")) }
            if let r = report {
                Section { Text(L("montecarlo.duration", r.durationSeconds)).font(.caption); Text(r.note).font(.caption) }
                ForEach(r.results) { s in
                    Section(s.name) {
                        Text(L("montecarlo.meanHits", s.meanMainHits, s.meanMainHitsCI.lower, s.meanMainHitsCI.upper)).font(Theme.monoSmall)
                        Text(L("montecarlo.anyPrize", s.anyPrizeRate * 100, s.anyPrizeCI.lower * 100, s.anyPrizeCI.upper * 100)).font(Theme.monoSmall)
                        Text(L("montecarlo.gof", Fmt.p(s.pValueVsTheory))).font(Theme.monoSmall)
                        Chart {
                            ForEach(0..<6, id: \.self) { k in
                                BarMark(x: .value("Trafienia", "\(k)"), y: .value("Udział", Double(s.mainHitCounts[k]) / Double(max(1, s.tickets))))
                                    .foregroundStyle(by: .value("Typ", L("analysis.observed"))).position(by: .value("Typ", L("analysis.observed")))
                                BarMark(x: .value("Trafienia", "\(k)"), y: .value("Udział", r.theoreticalMainHits[k]))
                                    .foregroundStyle(by: .value("Typ", L("analysis.expected"))).position(by: .value("Typ", L("analysis.expected")))
                            }
                        }
                        .frame(height: 160)
                        ForEach(s.tiers.filter { $0.count > 0 || $0.tier <= 3 }) { t in
                            Text(String(format: "%2d (%@): %d  %.2e [%.2e; %.2e]  teoria %.2e", t.tier, t.label, t.count, t.estimate, t.ci.lower, t.ci.upper, t.theoretical))
                                .font(.system(size: 10, design: .monospaced))
                        }
                    }
                }
            }
        }
        .navigationTitle(L("montecarlo.title"))
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("common.done")) { dismiss() } } }
        .onDisappear { task?.cancel() }
    }

    private func run() {
        running = true
        let reg = model.learning.registry
        var strategies: [(name: String, model: PredictiveModel)] = [("Uniform Random", UniformModel())]
        if reg.champion.family != .uniform { strategies.append((reg.champion.label, ModelFactory.make(reg.champion.config))) }
        strategies.append(("Historical Frequency", FrequencyModel()))
        strategies.append(("Bayesian", BayesianModel()))
        let draws = model.draws
        let n = simulations
        task = Task {
            let r = await MonteCarlo.run(strategies: strategies, history: draws, config: MonteCarloConfig(simulations: n, chunks: ProcessInfo.processInfo.activeProcessorCount))
            if !Task.isCancelled { report = r }
            running = false
        }
    }
}

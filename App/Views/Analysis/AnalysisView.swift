import SwiftUI
import Charts
import EJCore

struct AnalysisView: View {
    @Environment(AppModel.self) private var model
    @State private var vm = AnalysisViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker(L("analysis.section"), selection: $vm.section) {
                    ForEach(AnalysisViewModel.Section.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if model.draws.isEmpty {
                    ContentUnavailableView(L("dashboard.noData"), systemImage: "tray")
                } else if vm.isComputing && vm.frequency == nil {
                    ProgressView(L("analysis.computing")).padding(40)
                } else {
                    switch vm.section {
                    case .frequency: FrequencySection(vm: vm)
                    case .hotCold: HotColdSection(vm: vm)
                    case .cooccurrence: CooccurrenceSection(vm: vm)
                    case .structure: StructureSection(vm: vm)
                    case .randomness: RandomnessSection(vm: vm)
                    }
                }
            }
            .padding()
        }
        .navigationTitle(L("tab.analysis"))
        .task(id: "\(model.draws.count)-\(vm.window ?? 0)-\(vm.euroEraId)-\(vm.hotWindow)") { await vm.compute(draws: model.draws) }
    }
}

private struct WindowPicker: View {
    @Bindable var vm: AnalysisViewModel
    var body: some View {
        Picker(L("analysis.window"), selection: $vm.window) {
            ForEach(FrequencyAnalysis.standardWindows, id: \.self) { w in
                Text(w.map { L("analysis.lastN", $0) } ?? L("analysis.all")).tag(w)
            }
        }
        .pickerStyle(.menu)
    }
}

private struct FrequencySection: View {
    @Bindable var vm: AnalysisViewModel
    @State private var selected: Int?

    var body: some View {
        if let f = vm.frequency {
            Card(L("analysis.mainFrequency"), systemImage: "chart.bar") {
                WindowPicker(vm: vm)
                Text(L("analysis.chiSummary", f.drawCount, f.chiSquare, f.degreesOfFreedom, Fmt.p(f.pValue))).font(.caption)
                Chart {
                    ForEach(f.numbers) { n in
                        BarMark(x: .value("Liczba", n.number), y: .value("Częstość", n.rate))
                            .foregroundStyle(selected == n.number ? Theme.gold : Theme.navy.opacity(0.85))
                        RuleMark(x: .value("Liczba", n.number), yStart: .value("CI", n.rateCI.lower), yEnd: .value("CI", n.rateCI.upper))
                            .foregroundStyle(.gray.opacity(0.5))
                    }
                    RuleMark(y: .value("Teoria", f.numbers.first?.theoreticalRate ?? 0.1))
                        .foregroundStyle(Theme.gold).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5]))
                        .annotation(position: .top, alignment: .leading) { Text(L("analysis.theoretical")).font(.caption2) }
                }
                .chartXSelection(value: $selected)
                .frame(height: 220)
                if let s = selected, let n = f.numbers.first(where: { $0.number == s }) {
                    Text(L("analysis.numberDetail", n.number, n.count, n.expected, n.zScore, n.rateCI.lower * 100, n.rateCI.upper * 100))
                        .font(Theme.monoSmall)
                }
                HStack(alignment: .top) {
                    rankList(L("analysis.mostFrequent"), Array(f.mostFrequent.prefix(10)))
                    rankList(L("analysis.leastFrequent"), Array(f.leastFrequent.prefix(10)))
                }
                Text(L("analysis.frequencyNote")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        if let e = vm.euroFrequency {
            Card(L("analysis.euroFrequency"), systemImage: "star.circle") {
                Picker(L("analysis.era"), selection: $vm.euroEraId) {
                    ForEach(RuleBook.all) { r in Text(r.displayName).tag(r.id) }
                }
                .pickerStyle(.segmented)
                Text(L("analysis.chiSummary", e.drawCount, e.chiSquare, e.degreesOfFreedom, Fmt.p(e.pValue))).font(.caption)
                Chart(e.numbers) { n in
                    BarMark(x: .value("Euro", "\(n.number)"), y: .value("Liczba", n.count)).foregroundStyle(Theme.gold)
                    RuleMark(y: .value("Oczekiwane", n.expected)).foregroundStyle(Theme.navy).lineStyle(StrokeStyle(dash: [4]))
                }
                .frame(height: 160)
                Text(L("analysis.euroEraNote")).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func rankList(_ title: String, _ list: [NumberFrequency]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.bold())
            ForEach(list) { n in
                Text(String(format: "%2d  %4d  z=%+.2f", n.number, n.count, n.zScore)).font(Theme.monoSmall)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HotColdSection: View {
    @Bindable var vm: AnalysisViewModel

    var body: some View {
        if let h = vm.hotCold {
            VerdictBanner(text: h.disclaimer, positive: false)
            Card(L("analysis.hotCold"), systemImage: "thermometer.medium") {
                Picker(L("analysis.window"), selection: $vm.hotWindow) {
                    ForEach([10, 25, 50, 100], id: \.self) { Text(L("analysis.lastN", $0)).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(L("analysis.windowP", Fmt.p(h.windowPValue))).font(.caption)
                HStack(alignment: .top) {
                    list(L("analysis.hot"), Array(h.hot.prefix(10))) { "\($0.recentCount)× (\(String(format: "%+.1f", $0.recentZ))σ)" }
                    list(L("analysis.cold"), Array(h.cold.prefix(10))) { "\($0.recentCount)× (\(String(format: "%+.1f", $0.recentZ))σ)" }
                }
            }
            Card(L("analysis.overdue"), systemImage: "hourglass") {
                list(L("analysis.drawsSince"), Array(h.overdue.prefix(10))) {
                    L("analysis.gapDetail", $0.drawsSinceLastSeen ?? -1, $0.longestGap, $0.meanGap ?? 0)
                }
                Text(L("analysis.overdueNote")).font(.caption2).foregroundStyle(.secondary)
            }
            Card(L("analysis.rateChange"), systemImage: "arrow.up.arrow.down") {
                Chart(h.entries) { e in
                    BarMark(x: .value("Liczba", e.number), y: .value("Zmiana", e.rateChange * 100))
                        .foregroundStyle(e.rateChange >= 0 ? Theme.gold : Theme.graphite)
                }
                .frame(height: 160)
            }
        }
    }

    private func list(_ title: String, _ entries: [HotColdEntry], detail: @escaping (HotColdEntry) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold())
            ForEach(entries) { e in
                HStack { NumberBall(number: e.number, size: 24); Text(detail(e)).font(Theme.monoSmall) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Interaktywna mapa cieplna współwystępowania 50×50 (Canvas – wydajne rysowanie 2500 komórek).
private struct CooccurrenceSection: View {
    @Bindable var vm: AnalysisViewModel
    @State private var selection: (Int, Int)?

    var body: some View {
        if let c = vm.cooccurrence {
            Card(L("analysis.heatmap"), systemImage: "square.grid.3x3.fill") {
                WindowPicker(vm: vm)
                GeometryReader { geo in
                    let side = min(geo.size.width, geo.size.height)
                    let cell = side / 50
                    Canvas { ctx, _ in
                        let maxLift = max(1.5, c.topPairs.first?.lift ?? 2)
                        for a in 1...50 {
                            for b in 1...50 where a != b {
                                let lift = c.expectedPairCount > 0 ? Double(c.matrix[a][b]) / c.expectedPairCount : 0
                                let t = min(1, max(0, (lift - 0.5) / (maxLift - 0.5)))
                                let color = Color(hue: 0.62 - 0.5 * t, saturation: 0.75, brightness: 0.35 + 0.6 * t)
                                ctx.fill(Path(CGRect(x: CGFloat(b - 1) * cell, y: CGFloat(a - 1) * cell, width: cell, height: cell)), with: .color(color))
                            }
                        }
                        if let sel = selection {
                            let (a, b) = sel
                            ctx.stroke(Path(CGRect(x: CGFloat(b - 1) * cell, y: CGFloat(a - 1) * cell, width: cell, height: cell)), with: .color(.white), lineWidth: 2)
                        }
                    }
                    .frame(width: side, height: side)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        let a = Int(v.location.y / cell) + 1, b = Int(v.location.x / cell) + 1
                        if (1...50).contains(a), (1...50).contains(b), a != b { selection = (a, b) }
                    })
                }
                .aspectRatio(1, contentMode: .fit)
                .accessibilityLabel(L("analysis.heatmap"))
                if let sel = selection {
                    let (a, b) = sel
                    let pair = PairStat(a: min(a, b), b: max(a, b), count: c.matrix[a][b], expected: c.expectedPairCount,
                                        lift: c.expectedPairCount > 0 ? Double(c.matrix[a][b]) / c.expectedPairCount : 0,
                                        pValue: CooccurrenceAnalysis.poissonTwoSided(c.matrix[a][b], lambda: c.expectedPairCount))
                    Text(L("analysis.pairDetail", pair.a, pair.b, pair.count, pair.expected, pair.lift, Fmt.p(pair.pValue))).font(Theme.monoSmall)
                } else {
                    Text(L("analysis.heatmapHint")).font(.caption).foregroundStyle(.secondary)
                }
                Text(L("analysis.pairsSignificant", c.significantPairsBH, c.drawCount)).font(.caption)
            }
            Card(L("analysis.topPairs"), systemImage: "link") {
                ForEach(c.topPairs.prefix(10)) { p in
                    Text(String(format: "%2d–%2d  %3d× (oczek. %.1f)  lift %.2f  q=%@", p.a, p.b, p.count, p.expected, p.lift, Fmt.p(p.adjustedP)))
                        .font(Theme.monoSmall)
                }
            }
            Card(L("analysis.triples"), systemImage: "triangle") {
                ForEach(c.topTriples.prefix(10)) { t in
                    Text("\(t.numbers.map(String.init).joined(separator: "-"))  \(t.count)× (\(Fmt.num(t.expected, digits: 2)))").font(Theme.monoSmall)
                }
                Text(L("analysis.repeats", c.repeatedMainCombinations.count, c.repeatedFullCombinations)).font(.caption)
            }
            Card(L("analysis.euroPairs"), systemImage: "star.leadinghalf.filled") {
                ForEach(c.euroPairs.prefix(8)) { p in
                    Text(String(format: "%2d–%2d  %3d× (oczek. %.1f)  q=%@", p.a, p.b, p.count, p.expected, Fmt.p(p.adjustedP))).font(Theme.monoSmall)
                }
            }
        }
    }
}

private struct StructureSection: View {
    @Bindable var vm: AnalysisViewModel

    var body: some View {
        if let s = vm.structure {
            Card(L("analysis.sums"), systemImage: "sum") {
                WindowPicker(vm: vm)
                Text(L("analysis.sumSummary", s.meanSum, s.theoreticalMeanSum, s.theoreticalSumSD)).font(.caption)
                Chart {
                    ForEach(Array(s.sums.enumerated()), id: \.offset) { _, v in
                        BarMark(x: .value("Suma", v / 10 * 10), y: .value("Liczba", 1)).foregroundStyle(Theme.navy)
                    }
                }
                .frame(height: 150)
                Text(L("analysis.spacing", s.meanSpacing, s.theoreticalMeanSpacing)).font(.caption)
            }
            ForEach(s.all) { comp in
                Card(comp.name.capitalized, systemImage: "square.split.2x1") {
                    Text("χ²=\(Fmt.num(comp.chiSquare, digits: 2)), df=\(comp.degreesOfFreedom), p=\(Fmt.p(comp.pValue))").font(.caption)
                    Chart {
                        ForEach(comp.categories.indices, id: \.self) { i in
                            BarMark(x: .value("Kategoria", comp.categories[i]), y: .value("Obserwowane", comp.observed[i]))
                                .foregroundStyle(by: .value("Typ", L("analysis.observed")))
                                .position(by: .value("Typ", L("analysis.observed")))
                            BarMark(x: .value("Kategoria", comp.categories[i]), y: .value("Oczekiwane", comp.expectedCounts[i]))
                                .foregroundStyle(by: .value("Typ", L("analysis.expected")))
                                .position(by: .value("Typ", L("analysis.expected")))
                        }
                    }
                    .chartForegroundStyleScale([L("analysis.observed"): Theme.navy, L("analysis.expected"): Theme.gold])
                    .frame(height: 150)
                }
            }
        }
    }
}

private struct RandomnessSection: View {
    @Bindable var vm: AnalysisViewModel
    @State private var showAll = false

    var body: some View {
        if let r = vm.randomness {
            VerdictBanner(text: r.conclusion, positive: !r.anomalies.isEmpty)
            Card(L("analysis.anomalies"), systemImage: "exclamationmark.magnifyingglass") {
                if r.anomalies.isEmpty { Text(L("analysis.noAnomalies")).font(.callout) }
                ForEach(r.anomalies) { a in
                    VStack(alignment: .leading) {
                        Text(a.testName).font(.subheadline.bold())
                        Text("p=\(Fmt.p(a.pValue)), q(BH)=\(Fmt.p(a.adjustedP))").font(Theme.monoSmall)
                        Text(a.note).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Card(L("analysis.allTests", r.tests.count), systemImage: "list.bullet.rectangle") {
                Text(L("analysis.correctionNote", r.nominalRejections, r.tests.count, r.expectedFalsePositives)).font(.caption)
                Toggle(L("analysis.showAll"), isOn: $showAll)
                ForEach(showAll ? r.tests : r.tests.filter { $0.family != "test serii" && $0.family != "autokorelacja" || $0.nominallySignificant }) { t in
                    HStack {
                        Text(t.name).font(.caption).lineLimit(2)
                        Spacer()
                        Text("p \(Fmt.p(t.pValue))").font(Theme.monoSmall).foregroundStyle(t.nominallySignificant ? Color.orange : Color.secondary)
                        Text("Holm \(Fmt.p(t.holmP))").font(Theme.monoSmall).foregroundStyle(t.significantAfterCorrection ? Color.red : Color.secondary)
                    }
                }
            }
        }
    }
}

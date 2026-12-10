import SwiftUI
import Charts
import EJCore

/// AI Learning Center – monitorowanie samouczącego się silnika.
struct LearningCenterView: View {
    @Environment(AppModel.self) private var model
    @State private var logFilter: DecisionLogEntry.Kind?

    var body: some View {
        let s = model.learning
        let champion = s.registry.champion
        let champBT = s.lastBacktest?.results.first { $0.fingerprint == champion.config.fingerprint }
        let stats = LearningEngine.prospectiveStats(s.evaluations, records: s.ledger,
                                                    draws: Dictionary(model.draws.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a }))
        ScrollView {
            VStack(spacing: 14) {
                if let bt = s.lastBacktest { VerdictBanner(text: bt.verdict, positive: bt.anyModelBeatsRandom) }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    StatTile(label: L("learning.generation"), value: "v\(s.championGeneration)", footnote: champion.family.displayName)
                    StatTile(label: L("learning.draws"), value: "\(model.draws.count)")
                    StatTile(label: L("learning.experiments"), value: "\(s.experiments.experiments.count)", footnote: L("learning.confirmed", s.experiments.confirmedCount))
                    StatTile(label: L("learning.cycles"), value: "\(s.cycles.count)")
                    StatTile(label: L("learning.lastTraining"), value: s.lastTraining.map { Fmt.date($0, time: true) } ?? "—")
                    StatTile(label: L("learning.best"), value: champion.label)
                    StatTile(label: L("learning.historicalSkill"), value: champion.validation.map { Fmt.signedPct($0.validationBrierSkill) } ?? "—",
                             footnote: L("learning.inSample"))
                    StatTile(label: L("learning.oosSkill"), value: champBT.map { Fmt.signedPct($0.brierSkill) } ?? "—",
                             footnote: stats[champion.id].map { L("learning.prospective", $0.evaluatedDraws, $0.brierSkill * 100) })
                }
                Card(L("learning.skillChart"), systemImage: "chart.line.uptrend.xyaxis") {
                    if s.skillHistory.isEmpty {
                        Text(L("dashboard.noHistory")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Chart {
                            ForEach(s.skillHistory.suffix(400)) { p in
                                PointMark(x: .value("Data", p.date), y: .value("Skill %", p.holdoutSkill * 100))
                                    .foregroundStyle(by: .value("Model", p.modelVersionId)).symbolSize(20)
                            }
                            RuleMark(y: .value("Losowy", 0)).foregroundStyle(Theme.gold).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5]))
                                .annotation(position: .top, alignment: .leading) { Text(L("learning.randomLine")).font(.caption2) }
                        }
                        .frame(height: 200)
                    }
                    Text(L("learning.randomComparison")).font(.caption2).foregroundStyle(.secondary)
                }
                Card(L("learning.nextCycle"), systemImage: "clock") {
                    if model.isLearning {
                        HStack { ProgressView(); Text(model.learningProgress ?? "") }
                        Button(L("common.cancel"), role: .destructive) { model.cancelLearning() }
                    } else {
                        Text(L("learning.nextCycleText")).font(.caption)
                        ForEach(model.pendingBackgroundTasks, id: \.self) { Text($0).font(Theme.monoSmall) }
                    }
                    Button {
                        Task { await model.runLearning(deep: true, trigger: "ręczna głęboka analiza") }
                    } label: {
                        Label(L("learning.deep"), systemImage: "brain").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isLearning || model.draws.count < 30)
                    .accessibilityIdentifier("learning-deep")
                    Text(L("learning.deepNote")).font(.caption2).foregroundStyle(.secondary)
                }
                Card(L("learning.agent"), systemImage: "magnifyingglass.circle") {
                    if s.experiments.experiments.isEmpty { Text(L("learning.noExperiments")).font(.caption) }
                    ForEach(Array(s.experiments.experiments.suffix(15).reversed())) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(e.title).font(.caption.bold()).lineLimit(2)
                                Spacer()
                                Text(L("hypothesis.\(e.status.rawValue)")).font(.caption2.bold())
                                    .foregroundStyle(e.status == .confirmed ? Color.orange : e.status == .rejected ? Color.secondary : Color.blue)
                            }
                            Text("p=\(Fmt.p(e.pValue)) q=\(Fmt.p(e.qValue)) · n=\(e.drawCount) · \(e.effect)").font(.system(size: 10, design: .monospaced))
                            if let p = e.proposal { Text("→ " + p).font(.caption2).foregroundStyle(.blue) }
                        }
                    }
                }
                Card(L("learning.log"), systemImage: "text.book.closed") {
                    Picker(L("learning.filter"), selection: $logFilter) {
                        Text(L("learning.all")).tag(DecisionLogEntry.Kind?.none)
                        ForEach([DecisionLogEntry.Kind.promotion, .rejection, .rollback, .training, .experiment, .evaluation, .warning], id: \.self) {
                            Text(L("log.\($0.rawValue)")).tag(DecisionLogEntry.Kind?.some($0))
                        }
                    }
                    .pickerStyle(.menu)
                    let entries = s.decisionLog.filter { logFilter == nil || $0.kind == logFilter }.suffix(60).reversed()
                    if entries.isEmpty { Text(L("learning.noLog")).font(.caption) }
                    ForEach(Array(entries)) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Fmt.date(e.date, time: true)) · \(L("log.\(e.kind.rawValue)"))").font(.caption2).foregroundStyle(.secondary)
                            Text(e.message).font(.caption)
                        }
                        Divider()
                    }
                }
                Card(L("learning.memory"), systemImage: "externaldrive") {
                    Text(L("learning.memoryText", s.ledger.count, s.evaluations.count, s.registry.versions.count, s.anomalies.count)).font(.caption)
                    let chain = PredictionLedger.verify(s.ledger)
                    Label(chain.isEmpty ? L("learning.chainOK") : L("learning.chainBroken", chain.count),
                          systemImage: chain.isEmpty ? "checkmark.shield" : "xmark.shield")
                        .font(.caption).foregroundStyle(chain.isEmpty ? Color.green : Color.red)
                }
            }
            .padding()
        }
        .navigationTitle(L("tab.learning"))
        .task { await model.refreshPending() }
    }
}

import SwiftUI
import Charts
import EJCore

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                lastDrawCard
                HStack(spacing: 10) {
                    StatTile(label: L("dashboard.nextDraw"), value: Fmt.date(DrawSchedule.nextDraw(), time: true))
                    StatTile(label: L("dashboard.analyzed"), value: "\(model.draws.count)", footnote: L("dashboard.since2012"))
                }
                syncCard
                rankingCard
                proposalsCard
                effectivenessCard
                Button {
                    model.selectedTab = .generator
                } label: {
                    Label(L("dashboard.generate"), systemImage: "wand.and.stars").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("dashboard-generate")
                DisclaimerText()
            }
            .padding()
        }
        .navigationTitle(L("tab.dashboard"))
        .refreshable { await model.sync(trigger: "ręczne odświeżenie") }
    }

    private var lastDrawCard: some View {
        Card(L("dashboard.lastDraw"), systemImage: "circle.grid.cross") {
            if let d = model.latestDraw {
                HStack {
                    Text(Fmt.date(d.day.date)).font(.subheadline).foregroundStyle(.secondary)
                    if let n = d.drawNumber { Text("#\(n)").font(Theme.monoSmall).foregroundStyle(.secondary) }
                    Spacer()
                    Text(RuleBook.rules(id: d.ruleSetId)?.displayName ?? "").font(.caption2).foregroundStyle(.secondary)
                }
                TicketView(main: d.main, euro: d.euro, size: 38)
                if let j = d.jackpot {
                    Text(L("dashboard.jackpot") + ": " + Fmt.money(j, currency: d.jackpotCurrency ?? "PLN")).font(.callout)
                } else {
                    Text(L("dashboard.jackpotUnavailable")).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(L("dashboard.noData")).foregroundStyle(.secondary)
                Button(L("dashboard.configure")) { model.selectedTab = .settings }
            }
        }
    }

    private var syncCard: some View {
        Card(L("dashboard.dbStatus"), systemImage: "externaldrive.badge.checkmark") {
            HStack {
                switch model.syncState {
                case .idle: Label(L("sync.idle"), systemImage: "pause.circle")
                case .syncing: ProgressView(); Text(L("sync.syncing"))
                case .success(let n): Label(L("sync.success", n), systemImage: "checkmark.circle").foregroundStyle(.green)
                case .failed(let m): Label(m, systemImage: "xmark.octagon").foregroundStyle(.red)
                case .noKey: Label(L("sync.noKey"), systemImage: "key").foregroundStyle(.orange)
                }
                Spacer()
                Button { Task { await model.sync(trigger: "przycisk") } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(model.syncState == .syncing)
                    .accessibilityLabel(L("sync.now"))
            }
            .font(.callout)
            if let last = model.lastSync { Text(L("sync.last") + ": " + Fmt.date(last, time: true)).font(.caption).foregroundStyle(.secondary) }
            if !model.missingDays.isEmpty { Text(L("sync.missing", model.missingDays.count)).font(.caption).foregroundStyle(.orange) }
            if model.isLearning, let p = model.learningProgress {
                HStack { ProgressView(); Text(p).font(.caption) }
            }
        }
    }

    private var rankingCard: some View {
        Card(L("dashboard.ranking"), systemImage: "list.number") {
            if let report = model.learning.lastBacktest {
                VerdictBanner(text: report.verdict, positive: report.anyModelBeatsRandom)
                ForEach(Array(report.ranking.prefix(5).enumerated()), id: \.element.id) { i, r in
                    HStack {
                        Text("\(i + 1).").font(Theme.monoSmall).frame(width: 22, alignment: .leading)
                        Text(r.family.displayName).font(.subheadline)
                        Spacer()
                        Text(Fmt.signedPct(r.brierSkill)).font(Theme.monoSmall)
                            .foregroundStyle(r.significance.significant ? Color.green : Color.secondary)
                    }
                }
                Text(L("dashboard.rankingNote")).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(L("dashboard.noBacktest")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var proposalsCard: some View {
        Card(L("dashboard.proposals"), systemImage: "sparkles") {
            let preds = model.upcomingChampionPredictions
            if preds.isEmpty {
                Text(L("dashboard.noProposals")).font(.callout).foregroundStyle(.secondary)
            } else {
                Text(L("dashboard.proposalsBy", model.learning.registry.champion.label)).font(.caption).foregroundStyle(.secondary)
                ForEach(preds) { p in
                    ForEach(p.tickets, id: \.self) { t in TicketView(main: t.main, euro: t.euro, size: 28) }
                }
                Text(L("generator.jackpotProbability") + ": " + Fmt.odds(RuleBook.current.jackpotProbability)).font(.caption)
            }
        }
    }

    private var effectivenessCard: some View {
        Card(L("dashboard.effectiveness"), systemImage: "chart.xyaxis.line") {
            let points = Array(model.learning.skillHistory.suffix(300))
            if points.isEmpty {
                Text(L("dashboard.noHistory")).font(.callout).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(points) { p in
                        LineMark(x: .value("Data", p.date), y: .value("Skill", p.holdoutSkill * 100))
                            .foregroundStyle(by: .value("Model", p.modelVersionId))
                    }
                    RuleMark(y: .value("Losowy", 0)).foregroundStyle(Theme.gold).lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                }
                .chartYAxisLabel(L("dashboard.skillAxis"))
                .frame(height: 180)
            }
        }
    }
}

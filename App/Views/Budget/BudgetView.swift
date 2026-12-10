import SwiftUI
import SwiftData
import Charts
import EJCore

struct BudgetView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BetEntity.date, order: .reverse) private var bets: [BetEntity]
    @Query(sort: \WinEntity.date, order: .reverse) private var wins: [WinEntity]
    @AppStorage("monthlyLimit") private var monthlyLimit: Double = 0
    @AppStorage("costPerLine") private var costPerLine: Double = BudgetCalculator.defaultCostPerLinePLN
    @State private var showBet = false
    @State private var showWin = false

    var body: some View {
        let s = BudgetCalculator.summarize(bets: bets.map(\.entry), wins: wins.map(\.entry), monthlyLimit: monthlyLimit > 0 ? monthlyLimit : nil)
        List {
            Section {
                if s.limitExceeded { VerdictBanner(text: s.message, positive: true) } else { Text(s.message).font(.caption) }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    StatTile(label: L("budget.week"), value: Fmt.money(s.spentThisWeek))
                    StatTile(label: L("budget.month"), value: Fmt.money(s.spentThisMonth),
                             footnote: s.limitUsed.map { L("budget.limitUsed", $0 * 100) })
                    StatTile(label: L("budget.year"), value: Fmt.money(s.spentThisYear))
                    StatTile(label: L("budget.total"), value: Fmt.money(s.totalSpent))
                    StatTile(label: L("budget.won"), value: Fmt.money(s.totalWon))
                    StatTile(label: L("budget.balance"), value: Fmt.money(s.balance))
                    StatTile(label: "ROI", value: s.roi.map { Fmt.pct($0, digits: 1) } ?? "—")
                }
            }
            Section(L("budget.limit")) {
                HStack {
                    Text(L("budget.monthlyLimit"))
                    Spacer()
                    TextField("0", value: $monthlyLimit, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 100)
                    Text("PLN")
                }
                HStack {
                    Text(L("budget.costPerLine"))
                    Spacer()
                    TextField("12.5", value: $costPerLine, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 100)
                    Text("PLN")
                }
            }
            if !s.monthly.isEmpty {
                Section(L("budget.chart")) {
                    Chart {
                        ForEach(s.monthly.suffix(12)) { m in
                            BarMark(x: .value("Miesiąc", m.label), y: .value("PLN", m.spent))
                                .foregroundStyle(by: .value("Typ", L("budget.spent"))).position(by: .value("Typ", L("budget.spent")))
                            BarMark(x: .value("Miesiąc", m.label), y: .value("PLN", m.won))
                                .foregroundStyle(by: .value("Typ", L("budget.won"))).position(by: .value("Typ", L("budget.won")))
                        }
                    }
                    .chartForegroundStyleScale([L("budget.spent"): Theme.graphite, L("budget.won"): Theme.gold])
                    .frame(height: 200)
                }
            }
            Section(L("budget.bets")) {
                ForEach(bets) { b in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(Fmt.date(b.date)).font(.callout)
                            Text(L("budget.betLine", b.lines, Fmt.money(b.costPerLine)) + (b.note.isEmpty ? "" : " · " + b.note)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Fmt.money(Double(b.lines) * b.costPerLine)).font(Theme.monoSmall)
                    }
                }
                .onDelete { for i in $0 { context.delete(bets[i]) }; try? context.save() }
            }
            Section(L("budget.wins")) {
                ForEach(wins) { w in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(Fmt.date(w.date)).font(.callout)
                            Text((w.tier.map { L("mysets.tier", $0) } ?? "") + (w.note.isEmpty ? "" : " · " + w.note)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Fmt.money(w.amount)).font(Theme.monoSmall).foregroundStyle(.green)
                    }
                }
                .onDelete { for i in $0 { context.delete(wins[i]) }; try? context.save() }
            }
            Section { Text(L("budget.responsible")).font(.caption2).foregroundStyle(.secondary) }
        }
        .navigationTitle(L("tab.budget"))
        .toolbar {
            Menu {
                Button(L("budget.addBet"), systemImage: "cart") { showBet = true }
                Button(L("budget.addWin"), systemImage: "trophy") { showWin = true }
            } label: { Image(systemName: "plus") }
        }
        .sheet(isPresented: $showBet) { AddBetView(defaultCost: costPerLine) }
        .sheet(isPresented: $showWin) { AddWinView() }
    }
}

struct AddBetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let defaultCost: Double
    @State private var date = Date()
    @State private var lines = 1
    @State private var cost: Double = 0
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                DatePicker(L("history.date"), selection: $date, displayedComponents: .date)
                Stepper(L("budget.lines", lines), value: $lines, in: 1...100)
                HStack { Text(L("budget.costPerLine")); Spacer(); TextField("", value: $cost, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                TextField(L("mysets.note"), text: $note)
                Text(L("budget.total") + ": " + Fmt.money(Double(lines) * cost))
            }
            .navigationTitle(L("budget.addBet"))
            .onAppear { if cost == 0 { cost = defaultCost } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save")) {
                        context.insert(BetEntity(BetEntry(date: date, drawDay: DrawDay(date: date), lines: lines, costPerLine: cost, note: note)))
                        try? context.save(); dismiss()
                    }.disabled(cost <= 0)
                }
            }
        }
    }
}

struct AddWinView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var date = Date()
    @State private var amount: Double = 0
    @State private var tier = 0
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                DatePicker(L("history.date"), selection: $date, displayedComponents: .date)
                HStack { Text(L("budget.amount")); Spacer(); TextField("", value: $amount, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                Picker(L("budget.tier"), selection: $tier) {
                    Text("—").tag(0)
                    ForEach(PrizeTiers.tiers()) { t in Text("\(t.tier) (\(t.label))").tag(t.tier) }
                }
                TextField(L("mysets.note"), text: $note)
            }
            .navigationTitle(L("budget.addWin"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save")) {
                        context.insert(WinEntity(WinEntry(date: date, amount: amount, tier: tier == 0 ? nil : tier, note: note)))
                        try? context.save(); dismiss()
                    }.disabled(amount <= 0)
                }
            }
        }
    }
}

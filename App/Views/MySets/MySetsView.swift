import SwiftUI
import SwiftData
import EJCore

struct MySetsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(sort: \FavoriteSetEntity.createdAt, order: .reverse) private var favorites: [FavoriteSetEntity]
    @State private var showAdd = false

    var body: some View {
        List {
            Section {
                if favorites.isEmpty { Text(L("mysets.empty")).font(.callout).foregroundStyle(.secondary) }
                ForEach(favorites) { f in
                    VStack(alignment: .leading, spacing: 4) {
                        let last = model.latestDraw
                        TicketView(main: f.mainNumbers, euro: f.euroNumbers,
                                   hitsMain: Set(last?.main ?? []).intersection(f.mainNumbers),
                                   hitsEuro: Set(last?.euro ?? []).intersection(f.euroNumbers), size: 28)
                        HStack {
                            Text(GenerationMode(rawValue: f.mode)?.displayName ?? f.mode).font(.caption2)
                            Spacer()
                            if let d = last {
                                let h = f.ticket.hits(against: d)
                                let tier = PrizeTiers.tier(main: h.main, euro: h.euro)
                                Text(L("mysets.hits", d.day.iso, h.main, h.euro) + (tier.map { " · " + L("mysets.tier", $0) } ?? ""))
                                    .font(.caption2).foregroundStyle(tier == nil ? Color.secondary : Color.green)
                            }
                        }
                        if !f.note.isEmpty { Text(f.note).font(.caption) }
                        if !f.rationale.isEmpty {
                            DisclosureGroup(L("generator.rationale")) { Text(f.rationale).font(.caption2) }.font(.caption)
                        }
                    }
                }
                .onDelete { idx in
                    for i in idx { context.delete(favorites[i]) }
                    try? context.save()
                }
            } header: { Text(L("mysets.favorites")) } footer: { Text(L("mysets.footer")) }
            Section(L("mysets.history")) {
                let evals = Dictionary(model.learning.evaluations.map { ($0.predictionId, $0) }, uniquingKeysWith: { a, _ in a })
                let mine = model.learning.ledger.filter { $0.origin == "generator" }.sorted { $0.sequence > $1.sequence }
                if mine.isEmpty { Text(L("mysets.noRecorded")).font(.caption).foregroundStyle(.secondary) }
                ForEach(mine.prefix(50)) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(r.targetDay.iso) · \(r.family.displayName) · \(Fmt.date(r.createdAt, time: true))").font(.caption.bold())
                        ForEach(r.tickets, id: \.self) { t in TicketView(main: t.main, euro: t.euro, size: 22) }
                        if let e = evals[r.id] { Text(L("models.evalLine", e.meanMainHits, e.bestTier.map { "\($0)" } ?? "—")).font(.caption2) }
                        else { Text(L("mysets.pending")).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .navigationTitle(L("tab.mySets"))
        .toolbar { Button { showAdd = true } label: { Image(systemName: "plus") } }
        .sheet(isPresented: $showAdd) { AddFavoriteView() }
    }
}

struct AddFavoriteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var mains = ""
    @State private var euros = ""
    @State private var note = ""

    private var ticket: Ticket? {
        let m = mains.split(whereSeparator: { " ,;".contains($0) }).compactMap { Int($0) }
        let e = euros.split(whereSeparator: { " ,;".contains($0) }).compactMap { Int($0) }
        let t = Ticket(main: m, euro: e)
        return t.isValid() ? t : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(L("history.mainNumbers"), text: $mains).keyboardType(.numbersAndPunctuation)
                TextField(L("history.euroNumbers"), text: $euros).keyboardType(.numbersAndPunctuation)
                TextField(L("mysets.note"), text: $note)
                if ticket == nil && !mains.isEmpty { Text(L("mysets.invalid")).font(.caption).foregroundStyle(.red) }
            }
            .navigationTitle(L("mysets.add"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save")) {
                        if let t = ticket {
                            context.insert(FavoriteSetEntity(main: t.main, euro: t.euro, mode: "manual", note: note))
                            try? context.save(); dismiss()
                        }
                    }.disabled(ticket == nil)
                }
            }
        }
    }
}

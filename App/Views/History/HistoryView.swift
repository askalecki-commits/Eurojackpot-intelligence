import SwiftUI
import UniformTypeIdentifiers
import EJCore

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var eraFilter: String?
    @State private var showImporter = false
    @State private var exportDoc: ExportDocument?
    @State private var exportName = "eurojackpot.csv"
    @State private var showExporter = false
    @State private var showAdd = false
    @State private var message: String?

    /// Wyszukiwanie: fragment daty (np. „2024-05”) albo liczby oddzielone spacjami (wszystkie muszą wystąpić).
    private var filtered: [Draw] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let numbers = q.split(separator: " ").compactMap { Int($0) }
        return model.draws.reversed().filter { d in
            guard eraFilter == nil || d.ruleSetId == eraFilter else { return false }
            if q.isEmpty { return true }
            if q.contains("-") { return d.day.iso.contains(q) }
            if !numbers.isEmpty { return numbers.allSatisfy { d.main.contains($0) || d.euro.contains($0) } }
            return d.source.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
            Section {
                Picker(L("analysis.era"), selection: $eraFilter) {
                    Text(L("analysis.all")).tag(String?.none)
                    ForEach(RuleBook.all) { Text($0.displayName).tag(String?.some($0.id)) }
                }
                Text(L("history.count", filtered.count, model.draws.count)).font(.caption)
                if !model.missingDays.isEmpty {
                    DisclosureGroup(L("sync.missing", model.missingDays.count)) {
                        ForEach(model.missingDays.prefix(50), id: \.self) { Text($0.iso).font(Theme.monoSmall) }
                    }.font(.caption)
                }
                if !model.conflicts.isEmpty {
                    DisclosureGroup(L("history.conflicts", model.conflicts.count)) {
                        ForEach(model.conflicts.indices, id: \.self) { i in
                            let c = model.conflicts[i]
                            Text("\(c.existing.day.iso): \(Ticket(main: c.existing.main, euro: c.existing.euro).description) ≠ \(Ticket(main: c.incoming.main, euro: c.incoming.euro).description) (\(c.incoming.source))")
                                .font(Theme.monoSmall)
                        }
                    }.font(.caption).foregroundStyle(.orange)
                }
                if let m = message { Text(m).font(.caption).foregroundStyle(.green) }
            }
            Section {
                ForEach(filtered) { d in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(d.day.iso).font(Theme.monoSmall)
                            if let n = d.drawNumber { Text("#\(n)").font(.caption2).foregroundStyle(.secondary) }
                            Spacer()
                            Text(RuleBook.rules(id: d.ruleSetId)?.displayName ?? "?").font(.caption2).foregroundStyle(.secondary)
                        }
                        TicketView(main: d.main, euro: d.euro, size: 26)
                        Text(L("history.source", d.source, Fmt.date(d.updatedAt, time: true))).font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    .swipeActions { Button(L("common.delete"), role: .destructive) { model.deleteDraw(d) } }
                }
            }
        }
        .searchable(text: $search, prompt: L("history.search"))
        .navigationTitle(L("tab.history"))
        .toolbar {
            Menu {
                Button(L("history.add"), systemImage: "plus") { showAdd = true }
                Button(L("history.import"), systemImage: "square.and.arrow.down") { showImporter = true }
                Button(L("history.exportCSV"), systemImage: "tablecells") {
                    exportDoc = ExportDocument(data: Data(DrawCodec.exportCSV(model.draws).utf8), contentType: .commaSeparatedText)
                    exportName = "eurojackpot.csv"; showExporter = true
                }
                Button(L("history.exportJSON"), systemImage: "curlybraces") {
                    if let data = try? DrawCodec.exportJSON(model.draws) {
                        exportDoc = ExportDocument(data: data, contentType: .json); exportName = "eurojackpot.json"; showExporter = true
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.commaSeparatedText, .json, .plainText]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { message = L("history.readError"); return }
            var incoming: [Draw] = []
            var parseErrors = 0
            if url.pathExtension.lowercased() == "json" {
                incoming = (try? DrawCodec.importJSON(data)) ?? []
            } else {
                let r = DrawCodec.importCSV(String(decoding: data, as: UTF8.self), defaultSource: url.lastPathComponent)
                incoming = r.draws; parseErrors = r.errors.count
            }
            let report = model.importDraws(incoming)
            message = L("history.importResult", report.inserted.count, report.updated.count, report.unchanged, report.rejected.count + parseErrors, report.conflicts.count)
        }
        .fileExporter(isPresented: $showExporter, document: exportDoc, contentType: exportDoc?.contentType ?? .json, defaultFilename: exportName) { _ in }
        .sheet(isPresented: $showAdd) { AddDrawView { d in
            let r = model.importDraws([d])
            message = r.inserted.isEmpty ? L("history.addRejected") : L("history.added")
        } }
    }
}

struct AddDrawView: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (Draw) -> Void
    @State private var date = Date()
    @State private var mains = ""
    @State private var euros = ""
    @State private var number = ""

    private var draft: Draw? {
        let m = mains.split(whereSeparator: { " ,;".contains($0) }).compactMap { Int($0) }
        let e = euros.split(whereSeparator: { " ,;".contains($0) }).compactMap { Int($0) }
        guard m.count == 5, e.count == 2 else { return nil }
        return Draw(day: DrawDay(date: date), drawNumber: Int(number), main: m, euro: e, source: L("history.manual"))
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker(L("history.date"), selection: $date, displayedComponents: .date)
                TextField(L("history.mainNumbers"), text: $mains).keyboardType(.numbersAndPunctuation)
                TextField(L("history.euroNumbers"), text: $euros).keyboardType(.numbersAndPunctuation)
                TextField(L("history.drawNumber"), text: $number).keyboardType(.numberPad)
                if let d = draft {
                    let errs = DrawValidator.validate(d)
                    if errs.isEmpty { Label(L("history.valid"), systemImage: "checkmark.circle").foregroundStyle(.green) }
                    ForEach(errs, id: \.self) { Text($0.description).foregroundStyle(.red).font(.caption) }
                }
            }
            .navigationTitle(L("history.add"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save")) { if let d = draft { onSave(d); dismiss() } }
                        .disabled(draft.map { !DrawValidator.validate($0).isEmpty } ?? true)
                }
            }
        }
    }
}

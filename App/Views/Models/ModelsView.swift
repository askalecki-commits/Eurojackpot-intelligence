import SwiftUI
import EJCore

struct ModelsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let reg = model.learning.registry
        let stats = LearningEngine.prospectiveStats(model.learning.evaluations, records: model.learning.ledger,
                                                    draws: Dictionary(model.draws.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a }))
        List {
            Section {
                Text(L("models.intro")).font(.caption)
                HStack { Text(L("models.champion")); Spacer(); Text(reg.champion.label).bold() }
            }
            ForEach(ModelFamily.allCases) { fam in
                let versions = reg.versions.filter { $0.family == fam }.sorted { $0.version > $1.version }
                if !versions.isEmpty {
                    Section(fam.displayName) {
                        ForEach(versions) { v in
                            NavigationLink { ModelDetailView(versionId: v.id) } label: { ModelRow(version: v, stats: stats[v.id]) }
                        }
                    }
                }
            }
            Section(L("models.heavyAssessment")) { Text(L("models.heavyText")).font(.caption) }
        }
        .navigationTitle(L("tab.models"))
    }
}

struct ModelRow: View {
    let version: ModelVersion
    let stats: ProspectiveStats?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("v\(version.version)").font(Theme.mono)
                StatusBadge(status: version.status)
                if !version.enabled { Text(L("models.disabled")).font(.caption2).foregroundStyle(.secondary) }
                Spacer()
            }
            Text(version.config.fingerprint).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2)
            if let s = stats, s.evaluatedDraws > 0 {
                Text(L("models.prospective", s.evaluatedDraws, s.brierSkill * 100, Fmt.p(s.pValue))).font(.caption2)
            }
        }
    }
}

struct StatusBadge: View {
    let status: ModelStatus
    var body: some View {
        Text(L("status.\(status.rawValue)"))
            .font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.2), in: Capsule())
            .foregroundStyle(color)
    }
    private var color: Color {
        switch status {
        case .champion: return Theme.gold
        case .challenger: return .blue
        case .active: return .green
        case .retired: return .gray
        }
    }
}

struct ModelDetailView: View {
    @Environment(AppModel.self) private var model
    let versionId: String
    @State private var editedParams: [String: Double] = [:]
    @State private var message: String?

    var body: some View {
        if let v = model.learning.registry.version(id: versionId) {
            let records = model.learning.ledger.filter { $0.modelVersionId == v.id }.sorted { $0.sequence > $1.sequence }
            let evals = Dictionary(model.learning.evaluations.map { ($0.predictionId, $0) }, uniquingKeysWith: { a, _ in a })
            let bt = model.learning.lastBacktest?.results.first { $0.fingerprint == v.config.fingerprint }
            List {
                Section {
                    Toggle(L("models.enabled"), isOn: Binding(get: { v.enabled }, set: { model.setModelEnabled(v.id, $0) }))
                        .disabled(v.family == .uniform)
                    LabeledContent(L("models.status")) { StatusBadge(status: v.status) }
                    LabeledContent(L("models.created"), value: Fmt.date(v.createdAt, time: true))
                    LabeledContent(L("models.origin"), value: v.origin)
                    if let p = v.parentId { LabeledContent(L("models.parent"), value: p) }
                }
                Section(L("models.algorithm")) { Text(algorithmDescription(v.family)).font(.caption) }
                Section {
                    let space = ModelFactory.searchSpace(v.family)
                    if space.isEmpty && v.config.params.isEmpty {
                        Text(L("models.noParams")).font(.caption)
                    }
                    ForEach(space.keys.sorted(), id: \.self) { key in
                        let range = space[key]!
                        VStack(alignment: .leading) {
                            Text("\(key) = \(Fmt.num(editedParams[key] ?? v.config.params[key] ?? range.lowerBound, digits: ModelFactory.integerParams.contains(key) ? 0 : 3))")
                                .font(Theme.monoSmall)
                            Slider(value: Binding(get: { editedParams[key] ?? v.config.params[key] ?? range.lowerBound },
                                                  set: { editedParams[key] = ModelFactory.integerParams.contains(key) ? $0.rounded() : $0 }),
                                   in: range)
                        }
                    }
                    if !editedParams.isEmpty {
                        Button(L("models.saveVersion")) {
                            var p = v.config.params
                            for (k, val) in editedParams { p[k] = val }
                            if let nv = model.createVersion(from: v, params: p) { message = L("models.versionCreated", nv.label) }
                            editedParams = [:]
                        }
                    }
                    if let m = message { Text(m).font(.caption).foregroundStyle(.green) }
                } header: { Text(L("models.config")) } footer: { Text(L("models.versioningNote")) }
                if let val = v.validation {
                    Section(L("models.validation")) {
                        LabeledContent(L("models.validationSkill"), value: Fmt.signedPct(val.validationBrierSkill, digits: 4))
                        LabeledContent(L("models.holdoutSkill"), value: Fmt.signedPct(val.holdoutBrierSkill, digits: 4))
                        LabeledContent(L("models.holdoutP"), value: Fmt.p(val.holdoutPValue))
                        LabeledContent(L("models.overfitGap"), value: Fmt.num(val.overfitGap, digits: 5))
                    }
                }
                if let bt {
                    Section(L("models.testResults")) {
                        NavigationLink { BacktestDetailView(result: bt) } label: {
                            BacktestRow(rank: (model.learning.lastBacktest?.ranking.firstIndex { $0.id == bt.id } ?? 0) + 1, result: bt)
                        }
                    }
                }
                Section(L("models.quality")) { Text(qualityText(bt)).font(.caption) }
                Section(L("models.limitations")) { Text(v.family.limitations).font(.caption) }
                Section(L("models.history", records.count)) {
                    if records.isEmpty { Text(L("models.noHistory")).font(.caption) }
                    ForEach(records.prefix(30)) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(r.targetDay.iso) · #\(r.sequence)").font(.caption.bold())
                            let e = evals[r.id]
                            ForEach(r.tickets, id: \.self) { t in TicketView(main: t.main, euro: t.euro, size: 22) }
                            if let e { Text(L("models.evalLine", e.meanMainHits, e.bestTier.map { "\($0)" } ?? "—")).font(.caption2) }
                            Text("SHA-256 \(r.hash.prefix(16))…").font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(v.label)
        } else {
            ContentUnavailableView(L("models.notFound"), systemImage: "questionmark")
        }
    }

    private func qualityText(_ bt: ModelBacktestResult?) -> String {
        guard let bt else { return L("models.noQuality") }
        return bt.significance.significant ? L("models.qualitySignificant", bt.brierSkill * 100) : L("models.qualityNone", bt.brierSkill * 100, Fmt.p(bt.significance.holmP))
    }

    private func algorithmDescription(_ f: ModelFamily) -> String { L("algo.\(f.rawValue)") }
}

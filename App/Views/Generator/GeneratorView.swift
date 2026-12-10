import SwiftUI
import SwiftData
import EJCore

struct GeneratorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @State private var vm = GeneratorViewModel()
    @State private var savedMessage: String?

    var body: some View {
        Form {
            Section(L("generator.method")) {
                Picker(L("generator.mode"), selection: $vm.mode) {
                    ForEach(GenerationMode.allCases) { Text($0.displayName).tag($0) }
                }
                .accessibilityIdentifier("generator-mode")
                if vm.mode == .statistical {
                    Picker(L("generator.model"), selection: $vm.statisticalVersionId) {
                        Text(L("generator.championOrBayes")).tag(String?.none)
                        ForEach(model.learning.registry.evaluable.filter { $0.family != .uniform }) { v in Text(v.label).tag(String?.some(v.id)) }
                    }
                }
                Stepper(L("generator.count", vm.count), value: $vm.count, in: 1...10)
                    .accessibilityIdentifier("generator-count")
                Text(modeDescription).font(.caption).foregroundStyle(.secondary)
            }
            if vm.mode == .custom { customSection }
            Section {
                NumberGrid(range: 1...50, states: vm.mainStates) { vm.cycle($0, euro: false) }
                NumberGrid(range: 1...12, states: vm.euroStates, euro: true) { vm.cycle($0, euro: true) }
                Button(L("generator.clear"), role: .destructive) { vm.clearSelections() }
            } header: { Text(L("generator.lockExclude")) } footer: { Text(L("generator.gridHint")) }
            Section {
                Button {
                    vm.generate(draws: model.draws, registry: model.learning.registry)
                } label: {
                    Label(L("generator.generate"), systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("generator-generate")
                Button(L("generator.compare")) { vm.compareModels(draws: model.draws, registry: model.learning.registry) }
                if let e = vm.error { Text(e).foregroundStyle(.red).font(.callout) }
            }
            if !vm.results.isEmpty {
                Section {
                    ForEach(vm.results) { g in GeneratedTicketRow(ticket: g) { save(g) } }
                    Button(L("generator.recordPrediction")) {
                        model.recordUserPrediction(vm.results, config: vm.request(registry: model.learning.registry).statisticalModelFor(vm.mode))
                        savedMessage = L("generator.recorded")
                    }
                } header: { Text(L("generator.results")) } footer: { Text(L("generator.scoreVsProbability")) }
            }
            if !vm.comparison.isEmpty {
                Section(L("generator.comparison")) {
                    ForEach(vm.comparison, id: \.label) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.label).font(.caption.bold())
                            TicketView(main: item.ticket.ticket.main, euro: item.ticket.ticket.euro, size: 26)
                            Text(L("generator.score", item.ticket.score)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let m = savedMessage { Section { Text(m).font(.callout).foregroundStyle(.green) } }
            Section { DisclaimerText() }
        }
        .navigationTitle(L("tab.generator"))
    }

    private var modeDescription: String {
        switch vm.mode {
        case .random: return L("generator.desc.random")
        case .statistical: return L("generator.desc.statistical")
        case .aiEnsemble: return L("generator.desc.ensemble")
        case .historicalFrequency: return L("generator.desc.frequency")
        case .custom: return L("generator.desc.custom")
        }
    }

    private var customSection: some View {
        Section(L("generator.customStrategy")) {
            Picker(L("generator.baseModel"), selection: $vm.customBaseVersionId) {
                Text("Uniform Random").tag(String?.none)
                ForEach(model.learning.registry.evaluable.filter { $0.family != .uniform }) { v in Text(v.label).tag(String?.some(v.id)) }
            }
            Stepper(L("generator.evenRange", vm.evenMin, vm.evenMax), value: $vm.evenMin, in: 0...5)
            Stepper(L("generator.evenMax"), value: $vm.evenMax, in: 0...5)
            Stepper(L("generator.lowRange", vm.lowMin, vm.lowMax), value: $vm.lowMin, in: 0...5)
            Stepper(L("generator.lowMax"), value: $vm.lowMax, in: 0...5)
            Stepper(L("generator.sumRange", vm.sumMin, vm.sumMax), value: $vm.sumMin, in: 15...240, step: 5)
            Stepper(L("generator.sumMax"), value: $vm.sumMax, in: 15...240, step: 5)
            Toggle(L("generator.allowConsecutive"), isOn: $vm.allowConsecutive)
            Text(L("generator.customNote")).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func save(_ g: GeneratedTicket) {
        context.insert(FavoriteSetEntity(g))
        try? context.save()
        savedMessage = L("generator.saved")
    }
}

extension GenerationRequest {
    /// Konfiguracja modelu, z którego pochodzą zestawy danego trybu (do zapisu w rejestrze prognoz).
    func statisticalModelFor(_ mode: GenerationMode) -> ModelConfig {
        switch mode {
        case .random: return UniformModel().config
        case .statistical: return statisticalModel
        case .aiEnsemble: return ensembleModel
        case .historicalFrequency: return FrequencyModel().config
        case .custom: return custom.baseModel
        }
    }
}

struct NumberGrid: View {
    let range: ClosedRange<Int>
    let states: [Int: GeneratorViewModel.CellState]
    var euro = false
    let tap: (Int) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 4) {
            ForEach(Array(range), id: \.self) { n in
                let s = states[n] ?? .normal
                Button { tap(n) } label: {
                    Text("\(n)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(fill(s)))
                        .foregroundStyle(s == .normal ? Color.primary : .white)
                        .overlay(s == .excluded ? Rectangle().fill(Color.white).frame(height: 1.5).rotationEffect(.degrees(-30)) : nil)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(euro ? "Euro " : "")\(n) \(s == .locked ? L("generator.locked") : s == .excluded ? L("generator.excluded") : "")")
            }
        }
        .padding(.vertical, 4)
    }

    private func fill(_ s: GeneratorViewModel.CellState) -> Color {
        switch s {
        case .normal: return (euro ? Theme.gold : Theme.navy).opacity(0.12)
        case .locked: return euro ? Theme.gold : Theme.navy
        case .excluded: return Theme.graphite.opacity(0.6)
        }
    }
}

struct GeneratedTicketRow: View {
    let ticket: GeneratedTicket
    let onSave: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TicketView(main: ticket.ticket.main, euro: ticket.ticket.euro, size: 30)
                Spacer()
                Button(action: onSave) { Image(systemName: "star") }.buttonStyle(.borderless).accessibilityLabel(L("generator.saveFavorite"))
            }
            HStack {
                Text(L("generator.score", ticket.score)).font(.caption)
                Spacer()
                Text(L("generator.jackpotProbability") + " " + Fmt.odds(ticket.jackpotProbability)).font(.caption.bold())
            }
            DisclosureGroup(L("generator.rationale"), isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ticket.rationale, id: \.self) { Text("• " + $0).font(.caption2) }
                    Text(L("generator.anyPrize") + " " + Fmt.pct(ticket.anyPrizeProbability)).font(.caption2)
                }
            }
            .font(.caption)
        }
        .accessibilityIdentifier("generated-ticket")
    }
}

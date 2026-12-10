import Foundation
import EJCore

@MainActor
@Observable
final class GeneratorViewModel {
    enum CellState { case normal, locked, excluded }

    var mode: GenerationMode = .random
    var count = 3
    var mainStates: [Int: CellState] = [:]
    var euroStates: [Int: CellState] = [:]
    var statisticalVersionId: String?
    var custom = CustomStrategy()
    var evenMin = 0
    var evenMax = 5
    var lowMin = 0
    var lowMax = 5
    var sumMin = 15
    var sumMax = 240
    var allowConsecutive = true
    var customBaseVersionId: String?

    private(set) var results: [GeneratedTicket] = []
    private(set) var comparison: [(label: String, ticket: GeneratedTicket)] = []
    var error: String?

    func cycle(_ n: Int, euro: Bool) {
        var dict = euro ? euroStates : mainStates
        switch dict[n] ?? .normal {
        case .normal: dict[n] = .locked
        case .locked: dict[n] = .excluded
        case .excluded: dict[n] = nil
        }
        if euro { euroStates = dict } else { mainStates = dict }
    }

    func set(_ s: CellState, in euro: Bool) -> Set<Int> {
        Set((euro ? euroStates : mainStates).filter { $0.value == s }.map(\.key))
    }

    func clearSelections() { mainStates = [:]; euroStates = [:] }

    func request(registry: ModelRegistry) -> GenerationRequest {
        let champion = registry.champion.config
        let statistical = statisticalVersionId.flatMap { registry.version(id: $0)?.config }
            ?? (champion.family == .uniform ? BayesianModel().config : champion)
        let ensemble = registry.versions.filter { $0.family == .ensemble && $0.status != .retired }.max { $0.version < $1.version }?.config
            ?? EnsembleModel.defaultConfig()
        let strategy = CustomStrategy(baseModel: customBaseVersionId.flatMap { registry.version(id: $0)?.config } ?? UniformModel().config,
                                      evenCountRange: min(evenMin, evenMax)...max(evenMin, evenMax),
                                      lowCountRange: min(lowMin, lowMax)...max(lowMin, lowMax),
                                      sumRange: min(sumMin, sumMax)...max(sumMin, sumMax), allowConsecutive: allowConsecutive)
        return GenerationRequest(mode: mode, count: count, excludedMain: set(.excluded, in: false), lockedMain: set(.locked, in: false),
                                 excludedEuro: set(.excluded, in: true), lockedEuro: set(.locked, in: true), custom: strategy,
                                 statisticalModel: statistical, ensembleModel: ensemble)
    }

    func generate(draws: [Draw], registry: ModelRegistry) {
        error = nil
        var rng = Xoshiro256()
        do { results = try TicketGenerator.generate(request(registry: registry), history: draws, using: &rng) }
        catch let e as GeneratorError { error = e.description; results = [] }
        catch { self.error = error.localizedDescription; results = [] }
    }

    /// Porównanie propozycji wszystkich aktywnych modeli (po jednym zestawie na model).
    func compareModels(draws: [Draw], registry: ModelRegistry) {
        var rng = Xoshiro256()
        comparison = registry.evaluable.compactMap { v in
            let req = GenerationRequest(mode: v.family == .uniform ? .random : .statistical, count: 1,
                                        excludedMain: set(.excluded, in: false), lockedMain: set(.locked, in: false),
                                        excludedEuro: set(.excluded, in: true), lockedEuro: set(.locked, in: true), statisticalModel: v.config)
            guard let t = try? TicketGenerator.generate(req, history: draws, using: &rng).first else { return nil }
            return (v.label, t)
        }
    }
}

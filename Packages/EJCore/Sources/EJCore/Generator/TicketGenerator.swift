import Foundation

public enum GenerationMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case random, statistical, aiEnsemble, historicalFrequency, custom
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .random: return "Random Selection"
        case .statistical: return "Statistical Selection"
        case .aiEnsemble: return "AI Ensemble"
        case .historicalFrequency: return "Historical Frequency"
        case .custom: return "Custom Strategy"
        }
    }
}

/// Strategia własna użytkownika: filtry strukturalne nakładane na losowanie z wybranego modelu.
public struct CustomStrategy: Codable, Hashable, Sendable {
    public var baseModel: ModelConfig
    public var evenCountRange: ClosedRange<Int>
    public var lowCountRange: ClosedRange<Int>
    public var sumRange: ClosedRange<Int>
    public var allowConsecutive: Bool

    public init(baseModel: ModelConfig = ModelConfig(family: .uniform), evenCountRange: ClosedRange<Int> = 0...5,
                lowCountRange: ClosedRange<Int> = 0...5, sumRange: ClosedRange<Int> = 15...240, allowConsecutive: Bool = true) {
        self.baseModel = baseModel; self.evenCountRange = evenCountRange; self.lowCountRange = lowCountRange
        self.sumRange = sumRange; self.allowConsecutive = allowConsecutive
    }

    public func accepts(_ t: Ticket) -> Bool {
        let even = t.main.filter { $0 % 2 == 0 }.count
        let low = t.main.filter { $0 <= 25 }.count
        let sum = t.main.reduce(0, +)
        let consecutive = zip(t.main, t.main.dropFirst()).contains { $1 - $0 == 1 }
        return evenCountRange.contains(even) && lowCountRange.contains(low) && sumRange.contains(sum) && (allowConsecutive || !consecutive)
    }
}

public struct GenerationRequest: Sendable {
    public var mode: GenerationMode
    public var count: Int
    public var excludedMain: Set<Int>
    public var lockedMain: Set<Int>
    public var excludedEuro: Set<Int>
    public var lockedEuro: Set<Int>
    public var custom: CustomStrategy
    /// Konfiguracja modelu dla trybów statystycznych (np. aktualny champion).
    public var statisticalModel: ModelConfig
    public var ensembleModel: ModelConfig

    public init(mode: GenerationMode, count: Int = 1, excludedMain: Set<Int> = [], lockedMain: Set<Int> = [],
                excludedEuro: Set<Int> = [], lockedEuro: Set<Int> = [], custom: CustomStrategy = CustomStrategy(),
                statisticalModel: ModelConfig = BayesianModel().config, ensembleModel: ModelConfig = EnsembleModel.defaultConfig()) {
        self.mode = mode; self.count = count; self.excludedMain = excludedMain; self.lockedMain = lockedMain
        self.excludedEuro = excludedEuro; self.lockedEuro = lockedEuro; self.custom = custom
        self.statisticalModel = statisticalModel; self.ensembleModel = ensembleModel
    }
}

/// Wygenerowany zestaw wraz z uzasadnieniem. `score` (scoring statystyczny) jest ŚCIŚLE oddzielony od
/// `jackpotProbability` – rzeczywistego prawdopodobieństwa głównej wygranej, identycznego dla każdego zestawu.
public struct GeneratedTicket: Codable, Hashable, Identifiable, Sendable {
    public var id: String { ticket.description }
    public let ticket: Ticket
    public let mode: GenerationMode
    public let modelFingerprint: String
    /// Średni iloraz prawdopodobieństwa włączenia liczb wg modelu do wartości losowej (1,0 = przeciętny).
    public let score: Double
    public let rationale: [String]
    public let jackpotProbability: Double
    public let anyPrizeProbability: Double
}

public enum GeneratorError: Error, CustomStringConvertible, Equatable {
    case invalidCount, tooManyLocked, notEnoughNumbers, strategyTooRestrictive
    public var description: String {
        switch self {
        case .invalidCount: return "Liczba zestawów musi wynosić 1–10"
        case .tooManyLocked: return "Zablokowano więcej liczb, niż mieści zestaw"
        case .notEnoughNumbers: return "Po wykluczeniach zostało za mało liczb"
        case .strategyTooRestrictive: return "Filtry strategii są zbyt restrykcyjne – nie znaleziono zestawów"
        }
    }
}

public enum TicketGenerator {
    public static func generate<G: RandomNumberGenerator>(_ req: GenerationRequest, history: [Draw], rules: RuleSet = RuleBook.current,
                                                          using rng: inout G) throws -> [GeneratedTicket] {
        guard (1...10).contains(req.count) else { throw GeneratorError.invalidCount }
        let lockedM = req.lockedMain.subtracting(req.excludedMain), lockedE = req.lockedEuro.subtracting(req.excludedEuro)
        guard lockedM.count <= rules.mainCount, lockedE.count <= rules.euroCount else { throw GeneratorError.tooManyLocked }
        guard rules.mainMax - req.excludedMain.count >= rules.mainCount, rules.euroMax - req.excludedEuro.count >= rules.euroCount
        else { throw GeneratorError.notEnoughNumbers }
        let modelConfig: ModelConfig
        switch req.mode {
        case .random: modelConfig = UniformModel().config
        case .statistical: modelConfig = req.statisticalModel
        case .aiEnsemble: modelConfig = req.ensembleModel
        case .historicalFrequency: modelConfig = FrequencyModel().config
        case .custom: modelConfig = req.custom.baseModel
        }
        let model = ModelFactory.make(modelConfig)
        let dist = model.distribution(history: history, rules: rules)
        var tickets: [Ticket] = []
        var seen = Set<Ticket>()
        var attempts = 0
        while tickets.count < req.count && attempts < 5000 {
            attempts += 1
            let batch = model.tickets(count: 1, distribution: dist, rules: rules, excludedMain: req.excludedMain, lockedMain: lockedM,
                                      excludedEuro: req.excludedEuro, lockedEuro: lockedE, using: &rng)
            guard let t = batch.first else { break }
            if req.mode == .custom && !req.custom.accepts(t) { continue }
            if seen.insert(t).inserted { tickets.append(t) } // eliminacja identycznych zestawów
        }
        if tickets.isEmpty { throw req.mode == .custom ? GeneratorError.strategyTooRestrictive : GeneratorError.notEnoughNumbers }
        let pJ = rules.jackpotProbability
        let pAny = PrizeTiers.anyPrize(rules: rules)
        return tickets.map { t in
            let uM = Double(rules.mainCount) / Double(rules.mainMax)
            let score = t.main.reduce(0.0) { $0 + dist.main[$1 - 1] / uM } / Double(t.main.count)
            return GeneratedTicket(ticket: t, mode: req.mode, modelFingerprint: modelConfig.fingerprint, score: score,
                                   rationale: rationale(for: t, mode: req.mode, model: modelConfig, dist: dist, rules: rules, req: req),
                                   jackpotProbability: pJ, anyPrizeProbability: pAny)
        }
    }

    static func rationale(for t: Ticket, mode: GenerationMode, model: ModelConfig, dist: NumberDistribution, rules: RuleSet,
                          req: GenerationRequest) -> [String] {
        var r: [String] = []
        switch mode {
        case .random:
            r.append("Losowanie jednostajne: każda liczba ma identyczną szansę (generator Xoshiro256** zasiewany systemowym CSPRNG).")
        case .statistical, .aiEnsemble, .historicalFrequency, .custom:
            r.append("Liczby losowane proporcjonalnie do prawdopodobieństw modelu \(model.family.displayName) (\(model.fingerprint)).")
            let uM = Double(rules.mainCount) / Double(rules.mainMax)
            let details = t.main.map { String(format: "%d: %.3f (×%.2f)", $0, dist.main[$0 - 1], dist.main[$0 - 1] / uM) }
            r.append("Prawdopodobieństwa włączenia wg modelu: " + details.joined(separator: ", ") + ". Wartość losowa: 0,100.")
        }
        if mode == .custom { r.append("Zastosowano filtry strategii własnej (parzyste/niskie/suma/liczby kolejne).") }
        if !req.lockedMain.isEmpty || !req.lockedEuro.isEmpty { r.append("Zablokowane liczby: \((req.lockedMain.sorted() + req.lockedEuro.sorted()).map(String.init).joined(separator: ", ")).") }
        if !req.excludedMain.isEmpty || !req.excludedEuro.isEmpty { r.append("Wykluczono \(req.excludedMain.count + req.excludedEuro.count) liczb.") }
        let even = t.main.filter { $0 % 2 == 0 }.count, sum = t.main.reduce(0, +)
        r.append("Struktura: \(even) parzystych, \(5 - even) nieparzystych, suma \(sum) (średnia teoretyczna 127,5).")
        r.append(String(format: "Prawdopodobieństwo głównej wygranej: 1 : %.0f – takie samo dla KAŻDEGO zestawu, niezależnie od metody.", rules.combinations))
        return r
    }
}

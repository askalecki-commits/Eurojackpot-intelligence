import Foundation

/// Rozkład prognozy: prawdopodobieństwo włączenia każdej liczby do najbliższego losowania.
/// Suma `main` = 5, suma `euro` = 2. Model losowy daje 0,1 dla każdej liczby głównej.
/// To NIE jest „szansa wygranej” – to wejście do Brier Score i do konstrukcji zestawów.
public struct NumberDistribution: Codable, Hashable, Sendable {
    public let main: [Double]
    public let euro: [Double]
    public let ruleSetId: String

    public init(main: [Double], euro: [Double], ruleSetId: String) {
        self.main = main; self.euro = euro; self.ruleSetId = ruleSetId
    }

    public static func uniform(_ rules: RuleSet) -> NumberDistribution {
        NumberDistribution(main: [Double](repeating: Double(rules.mainCount) / Double(rules.mainMax), count: rules.mainMax),
                           euro: [Double](repeating: Double(rules.euroCount) / Double(rules.euroMax), count: rules.euroMax),
                           ruleSetId: rules.id)
    }

    /// Brier Score dla liczb głównych (średnia po 50 liczbach). Losowy model: 0,09.
    public func brierMain(_ draw: Draw) -> Double {
        let hit = Set(draw.main)
        var s = 0.0
        for i in 0..<main.count {
            let y = hit.contains(i + 1) ? 1.0 : 0.0
            s += (main[i] - y) * (main[i] - y)
        }
        return s / Double(main.count)
    }

    public func brierEuro(_ draw: Draw) -> Double {
        guard draw.ruleSetId == ruleSetId else { return .nan }
        let hit = Set(draw.euro)
        var s = 0.0
        for i in 0..<euro.count {
            let y = hit.contains(i + 1) ? 1.0 : 0.0
            s += (euro[i] - y) * (euro[i] - y)
        }
        return s / Double(euro.count)
    }

    /// Log-loss (entropia krzyżowa) liczb głównych.
    public func logLossMain(_ draw: Draw) -> Double {
        let hit = Set(draw.main)
        var s = 0.0
        for i in 0..<main.count {
            let p = min(max(main[i], 1e-6), 1 - 1e-6)
            s -= hit.contains(i + 1) ? log(p) : log(1 - p)
        }
        return s / Double(main.count)
    }
}

public enum ModelFamily: String, Codable, CaseIterable, Sendable, Identifiable {
    case uniform, frequency, wma, ewma, bayesian, cooccurrence, randomForest, onlineLogistic, neuralNet, ensemble
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .uniform: return "Uniform Random"
        case .frequency: return "Historical Frequency"
        case .wma: return "Weighted Moving Average"
        case .ewma: return "Exponential Weighted"
        case .bayesian: return "Bayesian (Beta-Binomial EB)"
        case .cooccurrence: return "Co-occurrence / Markov"
        case .randomForest: return "Random Forest"
        case .onlineLogistic: return "Online Logistic (SGD)"
        case .neuralNet: return "Neural Network (MLP)"
        case .ensemble: return "Ensemble"
        }
    }

    public var limitations: String {
        switch self {
        case .uniform: return "Model referencyjny. Przy uczciwej loterii żaden model nie może go trwale pokonać."
        case .frequency: return "Zakłada stałe, nierówne prawdopodobieństwa liczb. Przy losowaniu fizycznie uczciwym różnice częstości są szumem."
        case .wma: return "Liniowo waży ostatnie losowania – reaguje na krótkoterminowe fluktuacje, które przy niezależnych losowaniach nie mają mocy predykcyjnej."
        case .ewma: return "Wykładnicze ważenie – jak WMA; parametr połowicznego zaniku łatwo przeuczyć na danych historycznych."
        case .bayesian: return "Empiryczny Bayes ściąga estymaty do rozkładu jednostajnego; jeśli dane nie wykazują nadmiernej zmienności, model staje się losowy."
        case .cooccurrence: return "Testuje zależność Markowa (liczby z poprzedniego losowania) i współwystępowanie par. Bardzo dużo parametrów → ryzyko przeuczenia."
        case .randomForest: return "Klasyfikator na cechach historycznych. Bez rzeczywistego sygnału uczy się szumu; wymaga ścisłej walidacji walk-forward."
        case .onlineLogistic: return "Uczenie przyrostowe (SGD) – szybkie, ale liniowe; przy braku sygnału wagi dążą do zera."
        case .neuralNet: return "Mała sieć MLP. Głębsze sieci (LSTM) nie są uzasadnione: ~1000 losowań to za mało danych, a sygnał jest zerowy."
        case .ensemble: return "Łączy modele składowe. Połączenie modeli bez przewagi nie tworzy przewagi."
        }
    }
}

/// Konfiguracja modelu – parametry liczbowe; odcisk konfiguracji służy do wersjonowania.
public struct ModelConfig: Codable, Hashable, Sendable {
    public var family: ModelFamily
    public var params: [String: Double]
    /// Dla ensemble: konfiguracje składowych.
    public var members: [ModelConfig]

    public init(family: ModelFamily, params: [String: Double] = [:], members: [ModelConfig] = []) {
        self.family = family; self.params = params; self.members = members
    }

    public func value(_ key: String, default d: Double) -> Double { params[key] ?? d }

    /// Deterministyczny, czytelny odcisk konfiguracji.
    public var fingerprint: String {
        let p = params.keys.sorted().map { "\($0)=\(String(format: "%.6g", params[$0]!))" }.joined(separator: ",")
        let m = members.isEmpty ? "" : "[" + members.map(\.fingerprint).joined(separator: ";") + "]"
        return "\(family.rawValue)(\(p))\(m)"
    }

    public var hash: String { SHA256.hex(Data(fingerprint.utf8)) }
}

public protocol PredictiveModel: Sendable {
    var config: ModelConfig { get }
    /// Rozkład prognozy na podstawie WYŁĄCZNIE losowań z `history` (wszystkie przed losowaniem docelowym).
    func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution
}

public extension PredictiveModel {
    var family: ModelFamily { config.family }

    /// Zestawy losowane proporcjonalnie do prawdopodobieństw włączenia (z „temperaturą”).
    /// Losowanie (a nie wybór top-k) zapewnia różnorodność i uczciwe porównanie z modelem losowym.
    func tickets<G: RandomNumberGenerator>(count: Int, distribution d: NumberDistribution, rules: RuleSet,
                                           excludedMain: Set<Int> = [], lockedMain: Set<Int> = [],
                                           excludedEuro: Set<Int> = [], lockedEuro: Set<Int> = [],
                                           using rng: inout G) -> [Ticket] {
        var out: [Ticket] = []
        var seen = Set<Ticket>()
        var attempts = 0
        while out.count < count && attempts < count * 50 {
            attempts += 1
            guard let m = Sampling.weightedSubset(k: rules.mainCount, weights: d.main, excluded: excludedMain, forced: lockedMain, using: &rng),
                  let e = Sampling.weightedSubset(k: rules.euroCount, weights: d.euro, excluded: excludedEuro, forced: lockedEuro, using: &rng)
            else { break }
            let t = Ticket(main: m, euro: e)
            if seen.insert(t).inserted { out.append(t) }
        }
        return out
    }
}

public enum Inclusion {
    /// Przekształca dodatnie wagi w prawdopodobieństwa włączenia sumujące się do k (każde ≤ 1).
    public static func normalize(_ weights: [Double], k: Int) -> [Double] {
        let n = weights.count
        let w = weights.map { $0.isFinite ? max($0, 1e-12) : 1e-12 }
        var p = [Double](repeating: 0, count: n)
        var capped = Set<Int>()
        for _ in 0..<n {
            let free = (0..<n).filter { !capped.contains($0) }
            let remaining = Double(k - capped.count)
            let total = free.reduce(0.0) { $0 + w[$1] }
            var newlyCapped = false
            for i in free {
                p[i] = total > 0 ? remaining * w[i] / total : remaining / Double(free.count)
                if p[i] >= 1 { p[i] = 1; capped.insert(i); newlyCapped = true }
            }
            if !newlyCapped { break }
        }
        for i in capped { p[i] = 1 }
        return p
    }

    /// Ściąganie (shrinkage) rozkładu do jednostajnego: p' = λ·p + (1−λ)·k/n.
    public static func shrink(_ p: [Double], k: Int, lambda: Double) -> [Double] {
        let u = Double(k) / Double(p.count)
        return p.map { lambda * $0 + (1 - lambda) * u }
    }
}

public enum HistoryUtils {
    public static func era(_ history: [Draw], _ rules: RuleSet) -> [Draw] {
        history.filter { $0.ruleSetId == rules.id }
    }
}

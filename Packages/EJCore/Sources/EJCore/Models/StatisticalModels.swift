import Foundation

// MARK: - 1. Uniform Random (model referencyjny)

public struct UniformModel: PredictiveModel {
    public let config = ModelConfig(family: .uniform)
    public init() {}
    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution { .uniform(rules) }
}

// MARK: - Wspólne narzędzie: ważone liczności

enum WeightedCounts {
    /// Ważone liczności z `weight(age)` gdzie age = 0 dla najnowszego losowania.
    static func compute(_ sets: [[Int]], poolSize: Int, maxAge: Int?, weight: (Int) -> Double) -> (counts: [Double], totalWeight: Double) {
        var c = [Double](repeating: 0, count: poolSize)
        var tw = 0.0
        let n = sets.count
        let limit = maxAge.map { min($0, n) } ?? n
        for age in 0..<limit {
            let w = weight(age)
            tw += w
            for x in sets[n - 1 - age] where x >= 1 && x <= poolSize { c[x - 1] += w }
        }
        return (c, tw)
    }

    /// Prawdopodobieństwa włączenia z wygładzaniem Laplace'a (alpha w jednostkach „pseudo-losowań”).
    static func distribution(_ sets: [[Int]], poolSize: Int, picks: Int, maxAge: Int?, alpha: Double, shrink: Double,
                             weight: (Int) -> Double) -> [Double] {
        let (c, tw) = compute(sets, poolSize: poolSize, maxAge: maxAge, weight: weight)
        let p0 = Double(picks) / Double(poolSize)
        let rates = c.map { ($0 + alpha * p0) / (tw + alpha) }
        return Inclusion.shrink(Inclusion.normalize(rates, k: picks), k: picks, lambda: shrink)
    }
}

// MARK: - 2. Historical Frequency

public struct FrequencyModel: PredictiveModel {
    public let config: ModelConfig
    /// params: window (0 = cała historia), alpha (wygładzanie), shrink (0…1)
    public init(config: ModelConfig = ModelConfig(family: .frequency, params: ["window": 0, "alpha": 20, "shrink": 1])) {
        self.config = config
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        let window = Int(config.value("window", default: 0))
        let alpha = config.value("alpha", default: 20), shrink = config.value("shrink", default: 1)
        let mainSets = history.map(\.main)
        let euroSets = HistoryUtils.era(history, rules).map(\.euro)
        let m = WeightedCounts.distribution(mainSets, poolSize: rules.mainMax, picks: rules.mainCount,
                                            maxAge: window > 0 ? window : nil, alpha: alpha, shrink: shrink) { _ in 1 }
        let e = WeightedCounts.distribution(euroSets, poolSize: rules.euroMax, picks: rules.euroCount,
                                            maxAge: window > 0 ? window : nil, alpha: alpha, shrink: shrink) { _ in 1 }
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

// MARK: - 3. Weighted Moving Average

public struct WMAModel: PredictiveModel {
    public let config: ModelConfig
    /// params: window, alpha, shrink. Waga = (window − age).
    public init(config: ModelConfig = ModelConfig(family: .wma, params: ["window": 50, "alpha": 10, "shrink": 1])) {
        self.config = config
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        let window = max(2, Int(config.value("window", default: 50)))
        let alpha = config.value("alpha", default: 10), shrink = config.value("shrink", default: 1)
        let wf: (Int) -> Double = { Double(window - $0) }
        let m = WeightedCounts.distribution(history.map(\.main), poolSize: rules.mainMax, picks: rules.mainCount,
                                            maxAge: window, alpha: alpha, shrink: shrink, weight: wf)
        let e = WeightedCounts.distribution(HistoryUtils.era(history, rules).map(\.euro), poolSize: rules.euroMax,
                                            picks: rules.euroCount, maxAge: window, alpha: alpha, shrink: shrink, weight: wf)
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

// MARK: - 4. Exponential Weighted

public struct EWMAModel: PredictiveModel {
    public let config: ModelConfig
    /// params: halfLife (w losowaniach), alpha, shrink
    public init(config: ModelConfig = ModelConfig(family: .ewma, params: ["halfLife": 30, "alpha": 10, "shrink": 1])) {
        self.config = config
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        let hl = max(1, config.value("halfLife", default: 30))
        let alpha = config.value("alpha", default: 10), shrink = config.value("shrink", default: 1)
        let decay = pow(0.5, 1 / hl)
        let maxAge = Int(hl * 12)
        let wf: (Int) -> Double = { pow(decay, Double($0)) }
        let m = WeightedCounts.distribution(history.map(\.main), poolSize: rules.mainMax, picks: rules.mainCount,
                                            maxAge: maxAge, alpha: alpha, shrink: shrink, weight: wf)
        let e = WeightedCounts.distribution(HistoryUtils.era(history, rules).map(\.euro), poolSize: rules.euroMax,
                                            picks: rules.euroCount, maxAge: maxAge, alpha: alpha, shrink: shrink, weight: wf)
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

// MARK: - 5. Bayesian (Beta-Binomial, empiryczny Bayes)

/// Każda liczba ma nieznane prawdopodobieństwo θ_i ~ Beta(a, b) o średniej k/K.
/// Siła priora (a+b) jest estymowana metodą momentów z międzyliczbowej wariancji częstości:
/// jeżeli wariancja nie przekracza wariancji dwumianowej (brak heterogeniczności), prior staje się
/// nieskończenie silny i model sprowadza się do rozkładu jednostajnego. To uczciwy test hipotezy
/// „liczby mają różne prawdopodobieństwa”.
public struct BayesianModel: PredictiveModel {
    public let config: ModelConfig
    /// params: minStrength (dolne ograniczenie siły priora), window (0 = cała historia)
    public init(config: ModelConfig = ModelConfig(family: .bayesian, params: ["minStrength": 50, "window": 0])) {
        self.config = config
    }

    public static func posterior(_ sets: [[Int]], poolSize: Int, picks: Int, minStrength: Double) -> (probs: [Double], strength: Double) {
        let n = Double(sets.count)
        let p0 = Double(picks) / Double(poolSize)
        guard n > 0 else { return ([Double](repeating: p0, count: poolSize), .infinity) }
        var c = [Double](repeating: 0, count: poolSize)
        for s in sets { for x in s where x >= 1 && x <= poolSize { c[x - 1] += 1 } }
        let rates = c.map { $0 / n }
        let mean = rates.reduce(0, +) / Double(poolSize)
        let obsVar = rates.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(poolSize - 1)
        // Var(rate) = θ̄(1−θ̄)/n + Var(θ);  Var(θ) = θ̄(1−θ̄)/(s+1)
        let binomVar = p0 * (1 - p0) / n
        let excess = obsVar - binomVar
        var strength = Double.infinity
        if excess > 0 { strength = max(minStrength, p0 * (1 - p0) / excess - 1) }
        if !strength.isFinite { return ([Double](repeating: p0, count: poolSize), strength) }
        let a = strength * p0, b = strength * (1 - p0)
        let post = c.map { ($0 + a) / (n + a + b) }
        return (Inclusion.normalize(post, k: picks), strength)
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        let minS = config.value("minStrength", default: 50)
        let window = Int(config.value("window", default: 0))
        let h = window > 0 ? Array(history.suffix(window)) : history
        let era = HistoryUtils.era(h, rules)
        let m = BayesianModel.posterior(h.map(\.main), poolSize: rules.mainMax, picks: rules.mainCount, minStrength: minS).probs
        let e = BayesianModel.posterior(era.map(\.euro), poolSize: rules.euroMax, picks: rules.euroCount, minStrength: minS).probs
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

// MARK: - 6. Co-occurrence / Markov

/// Hipoteza zależności między kolejnymi losowaniami: P(i w t | j w t−1).
/// Macierz przejść z wygładzaniem w kierunku rozkładu jednostajnego; prognoza = średnia wierszy
/// odpowiadających liczbom z ostatniego losowania.
public struct CooccurrenceModel: PredictiveModel {
    public let config: ModelConfig
    /// params: alpha (wygładzanie macierzy przejść), window, shrink
    public init(config: ModelConfig = ModelConfig(family: .cooccurrence, params: ["alpha": 50, "window": 0, "shrink": 1])) {
        self.config = config
    }

    static func transition(_ sets: [[Int]], poolSize: Int, picks: Int, alpha: Double) -> [[Double]] {
        let p0 = Double(picks) / Double(poolSize)
        var counts = [[Double]](repeating: [Double](repeating: 0, count: poolSize), count: poolSize)
        var rowTotals = [Double](repeating: 0, count: poolSize)
        if sets.count >= 2 {
            for t in 1..<sets.count {
                for j in sets[t - 1] where j >= 1 && j <= poolSize {
                    rowTotals[j - 1] += 1
                    for i in sets[t] where i >= 1 && i <= poolSize { counts[j - 1][i - 1] += 1 }
                }
            }
        }
        return (0..<poolSize).map { j in (0..<poolSize).map { i in (counts[j][i] + alpha * p0) / (rowTotals[j] + alpha) } }
    }

    static func predict(_ sets: [[Int]], poolSize: Int, picks: Int, alpha: Double, shrink: Double) -> [Double] {
        guard let last = sets.last, sets.count >= 2 else { return [Double](repeating: Double(picks) / Double(poolSize), count: poolSize) }
        let T = transition(sets, poolSize: poolSize, picks: picks, alpha: alpha)
        var score = [Double](repeating: 0, count: poolSize)
        for j in last where j >= 1 && j <= poolSize { for i in 0..<poolSize { score[i] += T[j - 1][i] } }
        return Inclusion.shrink(Inclusion.normalize(score, k: picks), k: picks, lambda: shrink)
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        let alpha = config.value("alpha", default: 50), shrink = config.value("shrink", default: 1)
        let window = Int(config.value("window", default: 0))
        let h = window > 0 ? Array(history.suffix(window)) : history
        let m = CooccurrenceModel.predict(h.map(\.main), poolSize: rules.mainMax, picks: rules.mainCount, alpha: alpha, shrink: shrink)
        let e = CooccurrenceModel.predict(HistoryUtils.era(h, rules).map(\.euro), poolSize: rules.euroMax, picks: rules.euroCount,
                                          alpha: alpha, shrink: shrink)
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

// MARK: - 8. Ensemble

public struct EnsembleModel: PredictiveModel {
    public let config: ModelConfig
    let members: [PredictiveModel]

    /// params: "w0", "w1", … – wagi składowych (domyślnie równe).
    public init(config: ModelConfig) {
        self.config = config
        self.members = config.members.map { ModelFactory.make($0) }
    }

    public static func defaultConfig() -> ModelConfig {
        ModelConfig(family: .ensemble, params: [:], members: [
            ModelConfig(family: .frequency, params: ["window": 0, "alpha": 20, "shrink": 1]),
            ModelConfig(family: .ewma, params: ["halfLife": 30, "alpha": 10, "shrink": 1]),
            ModelConfig(family: .bayesian, params: ["minStrength": 50, "window": 0])
        ])
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        guard !members.isEmpty else { return .uniform(rules) }
        var weights = (0..<members.count).map { config.value("w\($0)", default: 1) }
        let tw = weights.reduce(0, +)
        weights = tw > 0 ? weights.map { $0 / tw } : [Double](repeating: 1 / Double(members.count), count: members.count)
        var m = [Double](repeating: 0, count: rules.mainMax)
        var e = [Double](repeating: 0, count: rules.euroMax)
        for (i, model) in members.enumerated() {
            let d = model.distribution(history: history, rules: rules)
            for k in 0..<m.count { m[k] += weights[i] * d.main[k] }
            for k in 0..<e.count { e[k] += weights[i] * d.euro[k] }
        }
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

// MARK: - Fabryka

public enum ModelFactory {
    public static func make(_ config: ModelConfig) -> PredictiveModel {
        switch config.family {
        case .uniform: return UniformModel()
        case .frequency: return FrequencyModel(config: config)
        case .wma: return WMAModel(config: config)
        case .ewma: return EWMAModel(config: config)
        case .bayesian: return BayesianModel(config: config)
        case .cooccurrence: return CooccurrenceModel(config: config)
        case .randomForest: return RandomForestModel(config: config)
        case .onlineLogistic: return OnlineLogisticModel(config: config)
        case .neuralNet: return NeuralNetModel(config: config)
        case .ensemble: return EnsembleModel(config: config.members.isEmpty ? EnsembleModel.defaultConfig() : config)
        }
    }

    /// Domyślne konfiguracje wszystkich rodzin (wersja 1 każdego modelu).
    public static func defaultConfigs() -> [ModelConfig] {
        [UniformModel().config, FrequencyModel().config, WMAModel().config, EWMAModel().config, BayesianModel().config,
         CooccurrenceModel().config, RandomForestModel().config, OnlineLogisticModel().config, NeuralNetModel().config,
         EnsembleModel.defaultConfig()]
    }

    /// Przestrzenie przeszukiwania hiperparametrów (dla AutoML / algorytmu genetycznego).
    public static func searchSpace(_ family: ModelFamily) -> [String: ClosedRange<Double>] {
        switch family {
        case .uniform, .ensemble: return [:]
        case .frequency: return ["window": 0...500, "alpha": 1...200, "shrink": 0...1]
        case .wma: return ["window": 10...300, "alpha": 1...200, "shrink": 0...1]
        case .ewma: return ["halfLife": 3...200, "alpha": 1...200, "shrink": 0...1]
        case .bayesian: return ["minStrength": 5...2000, "window": 0...800]
        case .cooccurrence: return ["alpha": 5...500, "window": 0...800, "shrink": 0...1]
        case .randomForest: return ["trees": 10...60, "maxDepth": 2...8, "minLeaf": 20...200, "trainDraws": 100...400]
        case .onlineLogistic: return ["learningRate": 0.001...0.2, "l2": 0...0.1, "trainDraws": 100...600]
        case .neuralNet: return ["hidden": 4...24, "learningRate": 0.001...0.1, "epochs": 1...6, "trainDraws": 100...400]
        }
    }

    /// Parametry całkowitoliczbowe (zaokrąglane przy mutacjach).
    public static let integerParams: Set<String> = ["window", "trees", "maxDepth", "minLeaf", "trainDraws", "hidden", "epochs"]
}

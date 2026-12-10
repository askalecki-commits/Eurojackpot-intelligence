import Foundation

@inline(__always) func sigmoid(_ z: Double) -> Double { 1 / (1 + exp(-max(-30, min(30, z)))) }

/// Standaryzacja cech (średnia/odchylenie liczone wyłącznie na zbiorze treningowym).
struct Standardizer {
    let mean: [Double], sd: [Double]
    init(_ x: [[Double]]) {
        let nf = x.first?.count ?? 0
        var m = [Double](repeating: 0, count: nf), s = [Double](repeating: 0, count: nf)
        for r in x { for f in 0..<nf { m[f] += r[f] } }
        let n = Double(max(1, x.count))
        m = m.map { $0 / n }
        for r in x { for f in 0..<nf { s[f] += (r[f] - m[f]) * (r[f] - m[f]) } }
        s = s.map { max(1e-9, ($0 / n).squareRoot()) }
        mean = m; sd = s
    }
    func apply(_ v: [Double]) -> [Double] { v.indices.map { (v[$0] - mean[$0]) / sd[$0] } }
}

/// Regresja logistyczna uczona przyrostowo (online SGD) w kolejności chronologicznej – każda obserwacja
/// jest „widziana” raz, tak jak w trybie strumieniowym po każdym nowym losowaniu.
final class OnlineLogisticLearner: FeatureLearner {
    let learningRate: Double, l2: Double
    init(learningRate: Double, l2: Double) { self.learningRate = learningRate; self.l2 = l2 }

    func fitPredict(train: (x: [[Double]], y: [Double]), predict: [[Double]], seed: UInt64) -> [Double] {
        let st = Standardizer(train.x)
        let nf = train.x.first?.count ?? 0
        var w = [Double](repeating: 0, count: nf)
        let prior = train.y.reduce(0, +) / Double(max(1, train.y.count))
        var b = log(max(1e-6, prior) / max(1e-6, 1 - prior))
        for (i, row) in train.x.enumerated() {
            let v = st.apply(row)
            var z = b
            for f in 0..<nf { z += w[f] * v[f] }
            let err = sigmoid(z) - train.y[i]
            let lr = learningRate / (1 + Double(i) / 5000)
            for f in 0..<nf { w[f] -= lr * (err * v[f] + l2 * w[f]) }
            b -= lr * err
        }
        return predict.map { row in
            let v = st.apply(row)
            var z = b
            for f in 0..<nf { z += w[f] * v[f] }
            return sigmoid(z)
        }
    }
}

/// Wielowarstwowy perceptron (1 warstwa ukryta, tanh) uczony SGD. Kandydat „deep learning” – zgodnie
/// z wynikami eksperymentów nie jest promowany bez przewagi na niezależnym zbiorze testowym.
final class MLPLearner: FeatureLearner {
    let hidden: Int, learningRate: Double, epochs: Int
    init(hidden: Int, learningRate: Double, epochs: Int) { self.hidden = hidden; self.learningRate = learningRate; self.epochs = epochs }

    func fitPredict(train: (x: [[Double]], y: [Double]), predict: [[Double]], seed: UInt64) -> [Double] {
        var rng = Xoshiro256(seed: seed)
        let st = Standardizer(train.x)
        let xs = train.x.map(st.apply)
        let nf = xs.first?.count ?? 0
        let scale = 1 / Double(max(1, nf)).squareRoot()
        var w1 = (0..<hidden).map { _ in (0..<nf).map { _ in (rng.nextUnit() * 2 - 1) * scale } }
        var b1 = [Double](repeating: 0, count: hidden)
        var w2 = (0..<hidden).map { _ in (rng.nextUnit() * 2 - 1) / Double(hidden).squareRoot() }
        let prior = train.y.reduce(0, +) / Double(max(1, train.y.count))
        var b2 = log(max(1e-6, prior) / max(1e-6, 1 - prior))
        var order = Array(0..<xs.count)
        var h = [Double](repeating: 0, count: hidden)
        for epoch in 0..<epochs {
            order.shuffle(using: &rng)
            let lr = learningRate / Double(1 + epoch)
            for i in order {
                let v = xs[i]
                for j in 0..<hidden {
                    var z = b1[j]
                    for f in 0..<nf { z += w1[j][f] * v[f] }
                    h[j] = tanh(z)
                }
                var out = b2
                for j in 0..<hidden { out += w2[j] * h[j] }
                let err = sigmoid(out) - train.y[i]
                for j in 0..<hidden {
                    let gH = err * w2[j] * (1 - h[j] * h[j])
                    w2[j] -= lr * err * h[j]
                    b1[j] -= lr * gH
                    for f in 0..<nf { w1[j][f] -= lr * gH * v[f] }
                }
                b2 -= lr * err
            }
        }
        return predict.map { row in
            let v = st.apply(row)
            var out = b2
            for j in 0..<hidden {
                var z = b1[j]
                for f in 0..<nf { z += w1[j][f] * v[f] }
                out += w2[j] * tanh(z)
            }
            return sigmoid(out)
        }
    }
}

public struct OnlineLogisticModel: PredictiveModel {
    public let config: ModelConfig
    public init(config: ModelConfig = ModelConfig(family: .onlineLogistic, params: ["learningRate": 0.02, "l2": 0.001, "trainDraws": 400, "shrink": 1])) {
        self.config = config
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        let l = OnlineLogisticLearner(learningRate: config.value("learningRate", default: 0.02), l2: config.value("l2", default: 0.001))
        let td = Int(config.value("trainDraws", default: 400)), shrink = config.value("shrink", default: 1)
        let m = MLPipeline.run(l, sets: history.map(\.main), poolSize: rules.mainMax, picks: rules.mainCount, trainDraws: td, shrink: shrink, seed: 1)
        let e = MLPipeline.run(l, sets: HistoryUtils.era(history, rules).map(\.euro), poolSize: rules.euroMax, picks: rules.euroCount,
                               trainDraws: td, shrink: shrink, seed: 2)
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

public struct NeuralNetModel: PredictiveModel {
    public let config: ModelConfig
    public init(config: ModelConfig = ModelConfig(family: .neuralNet, params: ["hidden": 12, "learningRate": 0.01, "epochs": 2, "trainDraws": 250, "shrink": 1, "seed": 7])) {
        self.config = config
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        let l = MLPLearner(hidden: Int(config.value("hidden", default: 12)), learningRate: config.value("learningRate", default: 0.01),
                           epochs: Int(config.value("epochs", default: 2)))
        let td = Int(config.value("trainDraws", default: 250)), shrink = config.value("shrink", default: 1)
        let seed = UInt64(config.value("seed", default: 7)) &+ UInt64(history.count)
        let m = MLPipeline.run(l, sets: history.map(\.main), poolSize: rules.mainMax, picks: rules.mainCount, trainDraws: td, shrink: shrink, seed: seed)
        let e = MLPipeline.run(l, sets: HistoryUtils.era(history, rules).map(\.euro), poolSize: rules.euroMax, picks: rules.euroCount,
                               trainDraws: td, shrink: shrink, seed: seed &+ 1)
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

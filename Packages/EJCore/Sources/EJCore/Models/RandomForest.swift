import Foundation

/// Drzewo regresyjne CART (redukcja wariancji) z kandydatami progów z kwantyli – implementacja w czystym Swifcie,
/// bez zależności od Create ML, dzięki czemu może być trenowane na urządzeniu i testowane walk-forward.
final class RegressionTree: @unchecked Sendable {
    indirect enum Node {
        case leaf(Double)
        case split(feature: Int, threshold: Double, left: Node, right: Node)
    }

    let maxDepth: Int
    let minLeaf: Int
    let mtry: Int
    private(set) var root: Node = .leaf(0)

    init(maxDepth: Int, minLeaf: Int, mtry: Int) {
        self.maxDepth = maxDepth; self.minLeaf = minLeaf; self.mtry = mtry
    }

    func fit<G: RandomNumberGenerator>(x: [[Double]], y: [Double], rows: [Int], thresholds: [[Double]], rng: inout G) {
        root = build(x: x, y: y, rows: rows, depth: 0, thresholds: thresholds, rng: &rng)
    }

    private func build<G: RandomNumberGenerator>(x: [[Double]], y: [Double], rows: [Int], depth: Int, thresholds: [[Double]], rng: inout G) -> Node {
        let n = Double(rows.count)
        let sum = rows.reduce(0.0) { $0 + y[$1] }
        let mean = n > 0 ? sum / n : 0
        if depth >= maxDepth || rows.count < 2 * minLeaf { return .leaf(mean) }
        let nf = x.first?.count ?? 0
        var feats = Array(0..<nf)
        feats.shuffle(using: &rng)
        var bestGain = 1e-12, bestF = -1, bestT = 0.0
        let sumSq = rows.reduce(0.0) { $0 + y[$1] * y[$1] }
        let parentSSE = sumSq - sum * sum / n
        for f in feats.prefix(mtry) {
            for thr in thresholds[f] {
                var nl = 0.0, sl = 0.0, sql = 0.0
                for r in rows where x[r][f] <= thr { nl += 1; sl += y[r]; sql += y[r] * y[r] }
                let nr = n - nl
                if nl < Double(minLeaf) || nr < Double(minLeaf) { continue }
                let sr = sum - sl, sqr = sumSq - sql
                let sse = (sql - sl * sl / nl) + (sqr - sr * sr / nr)
                let gain = parentSSE - sse
                if gain > bestGain { bestGain = gain; bestF = f; bestT = thr }
            }
        }
        if bestF < 0 { return .leaf(mean) }
        let left = rows.filter { x[$0][bestF] <= bestT }
        let right = rows.filter { x[$0][bestF] > bestT }
        return .split(feature: bestF, threshold: bestT,
                      left: build(x: x, y: y, rows: left, depth: depth + 1, thresholds: thresholds, rng: &rng),
                      right: build(x: x, y: y, rows: right, depth: depth + 1, thresholds: thresholds, rng: &rng))
    }

    func predict(_ v: [Double]) -> Double {
        var node = root
        while true {
            switch node {
            case .leaf(let p): return p
            case .split(let f, let t, let l, let r): node = v[f] <= t ? l : r
            }
        }
    }

    /// Ważność cech: suma liczby podziałów na danej cesze (prosty wskaźnik).
    func splitCounts(into counts: inout [Int]) {
        func visit(_ n: Node) {
            if case .split(let f, _, let l, let r) = n { counts[f] += 1; visit(l); visit(r) }
        }
        visit(root)
    }
}

final class RandomForestLearner: FeatureLearner {
    let trees: Int, maxDepth: Int, minLeaf: Int
    private(set) var featureSplitCounts: [Int] = []

    init(trees: Int, maxDepth: Int, minLeaf: Int) {
        self.trees = trees; self.maxDepth = maxDepth; self.minLeaf = minLeaf
    }

    static func quantileThresholds(_ x: [[Double]], bins: Int = 16) -> [[Double]] {
        guard let nf = x.first?.count else { return [] }
        return (0..<nf).map { f in
            let col = x.map { $0[f] }.sorted()
            var t = Set<Double>()
            for b in 1..<bins { t.insert(col[min(col.count - 1, b * col.count / bins)]) }
            return t.sorted()
        }
    }

    func fitPredict(train: (x: [[Double]], y: [Double]), predict: [[Double]], seed: UInt64) -> [Double] {
        var rng = Xoshiro256(seed: seed)
        let thresholds = RandomForestLearner.quantileThresholds(train.x)
        let nf = train.x.first?.count ?? 1
        let mtry = max(1, Int(Double(nf).squareRoot().rounded()))
        var preds = [Double](repeating: 0, count: predict.count)
        featureSplitCounts = [Int](repeating: 0, count: nf)
        let n = train.y.count
        for _ in 0..<trees {
            let rows = (0..<n).map { _ in Int.random(in: 0..<n, using: &rng) } // bootstrap
            let tree = RegressionTree(maxDepth: maxDepth, minLeaf: minLeaf, mtry: mtry)
            tree.fit(x: train.x, y: train.y, rows: rows, thresholds: thresholds, rng: &rng)
            tree.splitCounts(into: &featureSplitCounts)
            for i in predict.indices { preds[i] += tree.predict(predict[i]) / Double(trees) }
        }
        return preds
    }
}

// MARK: - 7. Random Forest

public struct RandomForestModel: PredictiveModel {
    public let config: ModelConfig
    /// params: trees, maxDepth, minLeaf, trainDraws, shrink, seed
    public init(config: ModelConfig = ModelConfig(family: .randomForest,
                                                  params: ["trees": 30, "maxDepth": 5, "minLeaf": 60, "trainDraws": 250, "shrink": 1, "seed": 42])) {
        self.config = config
    }

    public func distribution(history: [Draw], rules: RuleSet) -> NumberDistribution {
        let learner = RandomForestLearner(trees: Int(config.value("trees", default: 30)), maxDepth: Int(config.value("maxDepth", default: 5)),
                                          minLeaf: Int(config.value("minLeaf", default: 60)))
        let td = Int(config.value("trainDraws", default: 250)), shrink = config.value("shrink", default: 1)
        let seed = UInt64(config.value("seed", default: 42)) &+ UInt64(history.count)
        let m = MLPipeline.run(learner, sets: history.map(\.main), poolSize: rules.mainMax, picks: rules.mainCount,
                               trainDraws: td, shrink: shrink, seed: seed)
        let e = MLPipeline.run(learner, sets: HistoryUtils.era(history, rules).map(\.euro), poolSize: rules.euroMax,
                               picks: rules.euroCount, trainDraws: td, shrink: shrink, seed: seed &+ 1)
        return NumberDistribution(main: m, euro: e, ruleSetId: rules.id)
    }
}

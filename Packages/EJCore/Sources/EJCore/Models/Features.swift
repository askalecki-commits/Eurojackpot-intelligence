import Foundation

/// Budowa cech dla modeli ML. Cechy liczby x w chwili t korzystają WYŁĄCZNIE z losowań 0..<t
/// (prefiksowe liczności) – konstrukcyjnie wyklucza to wyciek danych z przyszłości.
public struct FeatureBuilder {
    public static let featureNames = ["rate10", "rate25", "rate50", "rate100", "rateAll", "gap", "inLast", "inLast2", "position", "even"]
    public static var featureCount: Int { featureNames.count }

    let sets: [[Int]]
    let poolSize: Int
    let p0: Double
    /// prefix[t][x] = liczba wystąpień x w losowaniach 0..<t (x indeksowane od 1).
    private var prefix: [[Int32]]
    /// lastSeen[t][x] = indeks ostatniego wystąpienia x przed t (−1 gdy brak).
    private var lastSeen: [[Int32]]

    public init(sets: [[Int]], poolSize: Int, picks: Int) {
        self.sets = sets
        self.poolSize = poolSize
        self.p0 = Double(picks) / Double(poolSize)
        var pre = [[Int32]](repeating: [Int32](repeating: 0, count: poolSize + 1), count: sets.count + 1)
        var ls = [[Int32]](repeating: [Int32](repeating: -1, count: poolSize + 1), count: sets.count + 1)
        for t in 0..<sets.count {
            pre[t + 1] = pre[t]
            ls[t + 1] = ls[t]
            for x in sets[t] where x >= 1 && x <= poolSize {
                pre[t + 1][x] += 1
                ls[t + 1][x] = Int32(t)
            }
        }
        prefix = pre
        lastSeen = ls
    }

    private func rate(_ x: Int, t: Int, window: Int) -> Double {
        let start = max(0, t - window)
        let len = t - start
        guard len > 0 else { return 1 }
        return Double(prefix[t][x] - prefix[start][x]) / Double(len) / p0
    }

    /// Wektor cech liczby x (1…poolSize) dla prognozy losowania o indeksie t.
    public func features(number x: Int, t: Int) -> [Double] {
        let last = lastSeen[t][x]
        let gap = last < 0 ? Double(t) : Double(t - 1 - Int(last))
        let inLast = t >= 1 && sets[t - 1].contains(x) ? 1.0 : 0.0
        let inLast2 = t >= 2 && sets[t - 2].contains(x) ? 1.0 : 0.0
        return [rate(x, t: t, window: 10), rate(x, t: t, window: 25), rate(x, t: t, window: 50), rate(x, t: t, window: 100),
                rate(x, t: t, window: t), min(5, gap * p0), inLast, inLast2, Double(x) / Double(poolSize), x % 2 == 0 ? 1 : 0]
    }

    public func label(number x: Int, t: Int) -> Double {
        sets[t].contains(x) ? 1 : 0
    }

    /// Zbiór treningowy: cele t w [from, to) (etykiety znane, bo t < sets.count).
    public func trainingSet(from: Int, to: Int) -> (x: [[Double]], y: [Double]) {
        var xs: [[Double]] = [], ys: [Double] = []
        let lo = max(1, from), hi = min(to, sets.count)
        guard lo < hi else { return (xs, ys) }
        xs.reserveCapacity((hi - lo) * poolSize)
        for t in lo..<hi {
            for x in 1...poolSize {
                xs.append(features(number: x, t: t))
                ys.append(label(number: x, t: t))
            }
        }
        return (xs, ys)
    }

    public var count: Int { sets.count }
}

/// Wspólna logika modeli ML: trenuj na ostatnich `trainDraws` losowaniach, prognozuj losowanie t = n.
protocol FeatureLearner {
    func fitPredict(train: (x: [[Double]], y: [Double]), predict: [[Double]], seed: UInt64) -> [Double]
}

enum MLPipeline {
    static func run(_ learner: FeatureLearner, sets: [[Int]], poolSize: Int, picks: Int, trainDraws: Int, shrink: Double, seed: UInt64) -> [Double] {
        let uniform = [Double](repeating: Double(picks) / Double(poolSize), count: poolSize)
        guard sets.count >= 30 else { return uniform }
        let fb = FeatureBuilder(sets: sets, poolSize: poolSize, picks: picks)
        let n = sets.count
        let train = fb.trainingSet(from: max(10, n - trainDraws), to: n)
        guard !train.y.isEmpty else { return uniform }
        let query = (1...poolSize).map { fb.features(number: $0, t: n) }
        let raw = learner.fitPredict(train: train, predict: query, seed: seed)
        return Inclusion.shrink(Inclusion.normalize(raw, k: picks), k: picks, lambda: shrink)
    }
}

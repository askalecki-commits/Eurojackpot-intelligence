import Foundation

public struct ConfidenceInterval: Codable, Hashable, Sendable {
    public let lower: Double
    public let upper: Double
    public let level: Double
    public init(lower: Double, upper: Double, level: Double) {
        self.lower = lower; self.upper = upper; self.level = level
    }
    public func contains(_ x: Double) -> Bool { x >= lower && x <= upper }
}

public enum Descriptive {
    public static func mean(_ x: [Double]) -> Double {
        x.isEmpty ? .nan : x.reduce(0, +) / Double(x.count)
    }

    /// Wariancja z próby (n − 1).
    public static func variance(_ x: [Double]) -> Double {
        guard x.count > 1 else { return 0 }
        let m = mean(x)
        return x.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(x.count - 1)
    }

    public static func standardDeviation(_ x: [Double]) -> Double { variance(x).squareRoot() }

    public static func quantile(_ x: [Double], _ q: Double) -> Double {
        guard !x.isEmpty else { return .nan }
        let s = x.sorted()
        let pos = q * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Int(pos.rounded(.up))
        return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
    }

    /// Przedział ufności dla średniej (t-Studenta przybliżony rozkładem normalnym dla n ≥ 30).
    public static func meanCI(_ x: [Double], level: Double = 0.95) -> ConfidenceInterval {
        let m = mean(x)
        guard x.count > 1 else { return ConfidenceInterval(lower: m, upper: m, level: level) }
        let z = SpecialFunctions.normalQuantile(0.5 + level / 2)
        let se = standardDeviation(x) / Double(x.count).squareRoot()
        return ConfidenceInterval(lower: m - z * se, upper: m + z * se, level: level)
    }

    /// Przedział Wilsona dla proporcji.
    public static func wilson(successes: Int, trials: Int, level: Double = 0.95) -> ConfidenceInterval {
        guard trials > 0 else { return ConfidenceInterval(lower: 0, upper: 1, level: level) }
        let z = SpecialFunctions.normalQuantile(0.5 + level / 2)
        let n = Double(trials)
        let p = Double(successes) / n
        let denom = 1 + z * z / n
        let center = (p + z * z / (2 * n)) / denom
        let half = z * ((p * (1 - p) / n + z * z / (4 * n * n)).squareRoot()) / denom
        return ConfidenceInterval(lower: max(0, center - half), upper: min(1, center + half), level: level)
    }

    /// Współczynnik autokorelacji z przesunięciem `lag`.
    public static func autocorrelation(_ x: [Double], lag: Int) -> Double {
        guard x.count > lag + 1 else { return .nan }
        let m = mean(x)
        let denom = x.reduce(0) { $0 + ($1 - m) * ($1 - m) }
        guard denom > 0 else { return 0 }
        var num = 0.0
        for i in 0..<(x.count - lag) { num += (x[i] - m) * (x[i + lag] - m) }
        return num / denom
    }
}

/// Korekty wielokrotnego testowania hipotez.
public enum MultipleTesting {
    public enum Method: String, Codable, CaseIterable, Sendable {
        case bonferroni, holm, benjaminiHochberg
    }

    public static func adjust(_ p: [Double], method: Method) -> [Double] {
        let m = p.count
        guard m > 0 else { return [] }
        switch method {
        case .bonferroni:
            return p.map { min(1, $0 * Double(m)) }
        case .holm:
            let order = p.indices.sorted { p[$0] < p[$1] }
            var adj = [Double](repeating: 0, count: m)
            var running = 0.0
            for (rank, idx) in order.enumerated() {
                let v = min(1, Double(m - rank) * p[idx])
                running = max(running, v)
                adj[idx] = running
            }
            return adj
        case .benjaminiHochberg:
            let order = p.indices.sorted { p[$0] < p[$1] }
            var adj = [Double](repeating: 0, count: m)
            var running = 1.0
            for rank in stride(from: m - 1, through: 0, by: -1) {
                let idx = order[rank]
                let v = min(1, p[idx] * Double(m) / Double(rank + 1))
                running = min(running, v)
                adj[idx] = running
            }
            return adj
        }
    }
}

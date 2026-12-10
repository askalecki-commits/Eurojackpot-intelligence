import Foundation

/// SplitMix64 – używany do zasiewania Xoshiro.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Xoshiro256** – szybki, deterministyczny generator o dobrych właściwościach statystycznych.
/// Deterministyczny seed zapewnia powtarzalność backtestów i symulacji.
public struct Xoshiro256: RandomNumberGenerator, Sendable {
    private var s: (UInt64, UInt64, UInt64, UInt64)

    public init(seed: UInt64) {
        var sm = SplitMix64(seed: seed)
        s = (sm.next(), sm.next(), sm.next(), sm.next())
    }

    /// Seed z systemowego, kryptograficznie bezpiecznego generatora.
    public init() {
        var sys = SystemRandomNumberGenerator()
        self.init(seed: sys.next())
    }

    @inline(__always) private static func rotl(_ x: UInt64, _ k: UInt64) -> UInt64 { (x << k) | (x >> (64 - k)) }

    public mutating func next() -> UInt64 {
        let result = Xoshiro256.rotl(s.1 &* 5, 7) &* 9
        let t = s.1 << 17
        s.2 ^= s.0
        s.3 ^= s.1
        s.1 ^= s.2
        s.0 ^= s.3
        s.2 ^= t
        s.3 = Xoshiro256.rotl(s.3, 45)
        return result
    }

    /// Liczba z przedziału [0, 1).
    public mutating func nextUnit() -> Double {
        Double(next() >> 11) * 0x1.0p-53
    }
}

public enum Sampling {
    /// Losowanie k różnych liczb z 1...n (częściowy Fisher–Yates).
    public static func uniformSubset<G: RandomNumberGenerator>(k: Int, of n: Int, using rng: inout G) -> [Int] {
        precondition(k <= n)
        var pool = Array(1...n)
        for i in 0..<k {
            let j = Int.random(in: i..<n, using: &rng)
            pool.swapAt(i, j)
        }
        return Array(pool[0..<k]).sorted()
    }

    /// Ważone losowanie bez zwracania (kolejne wybory proporcjonalne do wag pozostałych elementów).
    /// - Parameters:
    ///   - weights: wagi dla liczb 1...weights.count (indeks 0 → liczba 1).
    ///   - excluded: liczby wykluczone.
    ///   - forced: liczby, które muszą się znaleźć w wyniku.
    public static func weightedSubset<G: RandomNumberGenerator>(k: Int, weights: [Double], excluded: Set<Int> = [],
                                                                forced: Set<Int> = [], using rng: inout G) -> [Int]? {
        var chosen = Set(forced.filter { $0 >= 1 && $0 <= weights.count && !excluded.contains($0) })
        if chosen.count > k { return nil }
        var w = weights.map { max($0, 0) }
        for i in 0..<w.count where excluded.contains(i + 1) || chosen.contains(i + 1) { w[i] = 0 }
        while chosen.count < k {
            var total = w.reduce(0, +)
            if total <= 0 {
                // wszystkie wagi zerowe – równomiernie wśród dozwolonych
                for i in 0..<w.count where !excluded.contains(i + 1) && !chosen.contains(i + 1) { w[i] = 1 }
                total = w.reduce(0, +)
                if total <= 0 { return nil }
            }
            var r = Double.random(in: 0..<total, using: &rng)
            var pick = w.count - 1
            for i in 0..<w.count {
                r -= w[i]
                if r < 0 && w[i] > 0 { pick = i; break }
            }
            if w[pick] <= 0 { // zabezpieczenie numeryczne
                guard let idx = w.firstIndex(where: { $0 > 0 }) else { return nil }
                pick = idx
            }
            chosen.insert(pick + 1)
            w[pick] = 0
        }
        return chosen.sorted()
    }
}

import Foundation

/// Klasa wygranej i jej dokładne prawdopodobieństwo dla jednego zakładu.
public struct PrizeTier: Codable, Hashable, Identifiable, Sendable {
    public var id: Int { tier }
    public let tier: Int
    public let mainHits: Int
    public let euroHits: Int
    public let probability: Double
    public var label: String { "\(mainHits)+\(euroHits)" }
    public var odds: Double { 1 / probability }
}

public enum PrizeTiers {
    /// 12 klas wygranych EuroJackpot (kolejność oficjalna, klasa 1 = 5+2).
    public static let definition: [(Int, Int)] = [(5, 2), (5, 1), (5, 0), (4, 2), (4, 1), (3, 2), (4, 0), (2, 2), (3, 1), (3, 0), (1, 2), (2, 1)]

    public static func tiers(for rules: RuleSet = RuleBook.current) -> [PrizeTier] {
        definition.enumerated().map { idx, t in
            PrizeTier(tier: idx + 1, mainHits: t.0, euroHits: t.1, probability: probability(main: t.0, euro: t.1, rules: rules))
        }
    }

    /// P(dokładnie `main` trafień głównych i `euro` dodatkowych) dla jednego zakładu.
    public static func probability(main: Int, euro: Int, rules: RuleSet = RuleBook.current) -> Double {
        Combinatorics.hypergeometric(k: main, N: rules.mainMax, K: rules.mainCount, n: rules.mainCount) *
        Combinatorics.hypergeometric(k: euro, N: rules.euroMax, K: rules.euroCount, n: rules.euroCount)
    }

    public static func tier(main: Int, euro: Int) -> Int? {
        definition.firstIndex { $0.0 == main && $0.1 == euro }.map { $0 + 1 }
    }

    /// Prawdopodobieństwo dowolnej wygranej.
    public static func anyPrize(rules: RuleSet = RuleBook.current) -> Double {
        tiers(for: rules).reduce(0) { $0 + $1.probability }
    }

    /// Oczekiwana liczba trafień głównych na zakład przy losowym wyborze: 5·5/50 = 0,5.
    public static func expectedMainHits(rules: RuleSet = RuleBook.current) -> Double {
        Double(rules.mainCount * rules.mainCount) / Double(rules.mainMax)
    }

    public static func expectedEuroHits(rules: RuleSet = RuleBook.current) -> Double {
        Double(rules.euroCount * rules.euroCount) / Double(rules.euroMax)
    }

    /// Wariancja liczby trafień głównych (hipergeometryczny).
    public static func mainHitsVariance(rules: RuleSet = RuleBook.current) -> Double {
        let N = Double(rules.mainMax), K = Double(rules.mainCount), n = Double(rules.mainCount)
        return n * (K / N) * (1 - K / N) * (N - n) / (N - 1)
    }
}

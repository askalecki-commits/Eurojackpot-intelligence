import Foundation

/// Pojedyncze losowanie EuroJackpot.
public struct Draw: Codable, Hashable, Identifiable, Sendable {
    public var id: String { day.iso }
    public let day: DrawDay
    public var drawNumber: Int?
    /// Pięć liczb głównych, posortowanych rosnąco.
    public let main: [Int]
    /// Dwie liczby dodatkowe (Euro), posortowane rosnąco.
    public let euro: [Int]
    public let ruleSetId: String
    /// Kumulacja (jeżeli źródło ją podaje) i waluta.
    public var jackpot: Double?
    public var jackpotCurrency: String?
    public var source: String
    public var updatedAt: Date

    public init(day: DrawDay, drawNumber: Int? = nil, main: [Int], euro: [Int], ruleSetId: String? = nil,
                jackpot: Double? = nil, jackpotCurrency: String? = nil, source: String, updatedAt: Date = Date()) {
        self.day = day
        self.drawNumber = drawNumber
        self.main = main.sorted()
        self.euro = euro.sorted()
        self.ruleSetId = ruleSetId ?? RuleBook.rules(for: day)?.id ?? "UNKNOWN"
        self.jackpot = jackpot
        self.jackpotCurrency = jackpotCurrency
        self.source = source
        self.updatedAt = updatedAt
    }

    public var rules: RuleSet? { RuleBook.rules(id: ruleSetId) }

    /// Te same liczby (bez względu na metadane).
    public func sameNumbers(as other: Draw) -> Bool {
        main == other.main && euro == other.euro
    }
}

/// Zestaw liczb (zakład lub propozycja).
public struct Ticket: Codable, Hashable, Sendable, CustomStringConvertible {
    public let main: [Int]
    public let euro: [Int]

    public init(main: [Int], euro: [Int]) {
        self.main = main.sorted()
        self.euro = euro.sorted()
    }

    public var description: String {
        main.map(String.init).joined(separator: " ") + " | " + euro.map(String.init).joined(separator: " ")
    }

    public func isValid(for rules: RuleSet = RuleBook.current) -> Bool {
        Set(main).count == rules.mainCount && main.count == rules.mainCount &&
        main.allSatisfy { (1...rules.mainMax).contains($0) } &&
        Set(euro).count == rules.euroCount && euro.count == rules.euroCount &&
        euro.allSatisfy { (1...rules.euroMax).contains($0) }
    }

    public func hits(against draw: Draw) -> (main: Int, euro: Int) {
        (Set(main).intersection(draw.main).count, Set(euro).intersection(draw.euro).count)
    }
}

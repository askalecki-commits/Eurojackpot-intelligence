import Foundation

/// Prognoza zapisana PRZED losowaniem. Rekordy tworzą łańcuch skrótów SHA-256 (jak dziennik
/// append-only): każda modyfikacja historycznej prognozy łamie łańcuch i jest wykrywana przy weryfikacji.
public struct PredictionRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let sequence: Int
    public let createdAt: Date
    public let targetDay: DrawDay
    public let modelVersionId: String
    public let modelFingerprint: String
    public let family: ModelFamily
    public let tickets: [Ticket]
    public let distributionMain: [Double]
    public let distributionEuro: [Double]
    public let origin: String
    public let previousHash: String
    public let hash: String

    /// Kanoniczna treść podlegająca haszowaniu.
    static func payload(id: UUID, sequence: Int, createdAt: Date, targetDay: DrawDay, modelVersionId: String, fingerprint: String,
                        family: ModelFamily, tickets: [Ticket], dMain: [Double], dEuro: [Double], origin: String, previousHash: String) -> String {
        let ts = tickets.map(\.description).joined(separator: ";")
        let dm = dMain.map { String(format: "%.8f", $0) }.joined(separator: ",")
        let de = dEuro.map { String(format: "%.8f", $0) }.joined(separator: ",")
        return [id.uuidString, String(sequence), String(format: "%.0f", createdAt.timeIntervalSince1970), targetDay.iso, modelVersionId,
                fingerprint, family.rawValue, ts, dm, de, origin, previousHash].joined(separator: "|")
    }

    public var computedHash: String {
        SHA256.hex(Data(PredictionRecord.payload(id: id, sequence: sequence, createdAt: createdAt, targetDay: targetDay,
                                                 modelVersionId: modelVersionId, fingerprint: modelFingerprint, family: family,
                                                 tickets: tickets, dMain: distributionMain, dEuro: distributionEuro, origin: origin,
                                                 previousHash: previousHash).utf8))
    }
}

/// Wynik porównania prognozy z losowaniem – przechowywany osobno, nie zmienia rekordu prognozy.
public struct PredictionEvaluation: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID { predictionId }
    public let predictionId: UUID
    public let modelVersionId: String
    public let family: ModelFamily
    public let targetDay: DrawDay
    public let mainHits: [Int]
    public let euroHits: [Int]
    public let bestTier: Int?
    public let brierMain: Double
    public let brierUniform: Double
    public let evaluatedAt: Date

    public var meanMainHits: Double { mainHits.isEmpty ? 0 : Double(mainHits.reduce(0, +)) / Double(mainHits.count) }
}

public enum LedgerError: Error, CustomStringConvertible, Equatable {
    case drawAlreadyHappened(DrawDay)
    case brokenChain(sequence: Int)
    case hashMismatch(sequence: Int)
    case createdAfterDraw(sequence: Int)

    public var description: String {
        switch self {
        case .drawAlreadyHappened(let d): return "Losowanie \(d) już się odbyło – nie można zapisać prognozy wstecz"
        case .brokenChain(let s): return "Przerwany łańcuch prognoz przy rekordzie #\(s)"
        case .hashMismatch(let s): return "Rekord #\(s) został zmodyfikowany (niezgodny skrót)"
        case .createdAfterDraw(let s): return "Rekord #\(s) utworzono po losowaniu"
        }
    }
}

public enum PredictionLedger {
    public static let genesisHash = String(repeating: "0", count: 64)

    /// Tworzy kolejny rekord łańcucha. Odrzuca prognozy dla losowań, które już się odbyły.
    public static func append(to chain: [PredictionRecord], targetDay: DrawDay, modelVersionId: String, config: ModelConfig,
                              tickets: [Ticket], distribution: NumberDistribution, origin: String, now: Date = Date()) throws -> PredictionRecord {
        guard now < drawTime(targetDay) else { throw LedgerError.drawAlreadyHappened(targetDay) }
        let prev = chain.max { $0.sequence < $1.sequence }
        let seq = (prev?.sequence ?? 0) + 1
        let prevHash = prev?.hash ?? genesisHash
        let id = UUID()
        // Pełne sekundy: format ISO 8601 w JSON przechowuje sekundy – skrót musi być stabilny po zapisie i odczycie.
        let created = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        let payload = PredictionRecord.payload(id: id, sequence: seq, createdAt: created, targetDay: targetDay, modelVersionId: modelVersionId,
                                               fingerprint: config.fingerprint, family: config.family, tickets: tickets,
                                               dMain: distribution.main, dEuro: distribution.euro, origin: origin, previousHash: prevHash)
        return PredictionRecord(id: id, sequence: seq, createdAt: created, targetDay: targetDay, modelVersionId: modelVersionId,
                                modelFingerprint: config.fingerprint, family: config.family, tickets: tickets,
                                distributionMain: distribution.main, distributionEuro: distribution.euro, origin: origin,
                                previousHash: prevHash, hash: SHA256.hex(Data(payload.utf8)))
    }

    /// Godzina losowania danego dnia (czas helsiński).
    public static func drawTime(_ day: DrawDay) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = DrawSchedule.timeZone
        let (h, m) = (21, 0) // wtorek i piątek: losowanie ok. 20:00–21:00 CET = 21:00–22:00 czasu helsińskiego (granica konserwatywna)
        return cal.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: h, minute: m))!
    }

    /// Weryfikuje integralność całego łańcucha.
    public static func verify(_ chain: [PredictionRecord]) -> [LedgerError] {
        var errors: [LedgerError] = []
        var prevHash = genesisHash
        for (i, r) in chain.sorted(by: { $0.sequence < $1.sequence }).enumerated() {
            if r.sequence != i + 1 || r.previousHash != prevHash { errors.append(.brokenChain(sequence: r.sequence)) }
            if r.computedHash != r.hash { errors.append(.hashMismatch(sequence: r.sequence)) }
            if r.createdAt >= drawTime(r.targetDay) { errors.append(.createdAfterDraw(sequence: r.sequence)) }
            prevHash = r.hash
        }
        return errors
    }

    public static func evaluate(_ r: PredictionRecord, against draw: Draw) -> PredictionEvaluation? {
        guard r.targetDay == draw.day else { return nil }
        let hits = r.tickets.map { $0.hits(against: draw) }
        let rules = RuleBook.rules(id: draw.ruleSetId) ?? RuleBook.current
        let dist = NumberDistribution(main: r.distributionMain, euro: r.distributionEuro, ruleSetId: rules.id)
        let best = hits.compactMap { PrizeTiers.tier(main: $0.main, euro: $0.euro) }.min()
        return PredictionEvaluation(predictionId: r.id, modelVersionId: r.modelVersionId, family: r.family, targetDay: draw.day,
                                    mainHits: hits.map(\.main), euroHits: hits.map(\.euro), bestTier: best,
                                    brierMain: dist.brierMain(draw), brierUniform: NumberDistribution.uniform(rules).brierMain(draw),
                                    evaluatedAt: Date())
    }
}

import Foundation
import SwiftData
import EJCore

/// Losowanie w bazie SwiftData. Klucz unikalny = dzień losowania (ochrona przed duplikatami na poziomie bazy).
@Model
final class DrawEntity {
    @Attribute(.unique) var day: String
    var drawNumber: Int?
    var mainNumbers: [Int]
    var euroNumbers: [Int]
    var ruleSetId: String
    var jackpot: Double?
    var jackpotCurrency: String?
    var source: String
    var updatedAt: Date

    init(_ d: Draw) {
        day = d.day.iso; drawNumber = d.drawNumber; mainNumbers = d.main; euroNumbers = d.euro; ruleSetId = d.ruleSetId
        jackpot = d.jackpot; jackpotCurrency = d.jackpotCurrency; source = d.source; updatedAt = d.updatedAt
    }

    func update(from d: Draw) {
        drawNumber = d.drawNumber; jackpot = d.jackpot; jackpotCurrency = d.jackpotCurrency; updatedAt = d.updatedAt
    }

    var draw: Draw? {
        guard let dd = DrawDay(day) else { return nil }
        return Draw(day: dd, drawNumber: drawNumber, main: mainNumbers, euro: euroNumbers, ruleSetId: ruleSetId,
                    jackpot: jackpot, jackpotCurrency: jackpotCurrency, source: source, updatedAt: updatedAt)
    }
}

@Model
final class BetEntity {
    @Attribute(.unique) var id: UUID
    var date: Date
    var drawDay: String?
    var lines: Int
    var costPerLine: Double
    var note: String

    init(_ b: BetEntry) {
        id = b.id; date = b.date; drawDay = b.drawDay?.iso; lines = b.lines; costPerLine = b.costPerLine; note = b.note
    }

    var entry: BetEntry { BetEntry(id: id, date: date, drawDay: drawDay.flatMap(DrawDay.init), lines: lines, costPerLine: costPerLine, note: note) }
}

@Model
final class WinEntity {
    @Attribute(.unique) var id: UUID
    var date: Date
    var amount: Double
    var tier: Int?
    var note: String

    init(_ w: WinEntry) { id = w.id; date = w.date; amount = w.amount; tier = w.tier; note = w.note }

    var entry: WinEntry { WinEntry(id: id, date: date, amount: amount, tier: tier, note: note) }
}

/// Ulubiony zestaw użytkownika.
@Model
final class FavoriteSetEntity {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var mainNumbers: [Int]
    var euroNumbers: [Int]
    var mode: String
    var modelFingerprint: String
    var rationale: String
    var note: String

    init(_ g: GeneratedTicket, note: String = "") {
        id = UUID(); createdAt = Date(); mainNumbers = g.ticket.main; euroNumbers = g.ticket.euro; mode = g.mode.rawValue
        modelFingerprint = g.modelFingerprint; rationale = g.rationale.joined(separator: "\n"); self.note = note
    }

    init(main: [Int], euro: [Int], mode: String, note: String) {
        id = UUID(); createdAt = Date(); mainNumbers = main.sorted(); euroNumbers = euro.sorted(); self.mode = mode
        modelFingerprint = ""; rationale = ""; self.note = note
    }

    var ticket: Ticket { Ticket(main: mainNumbers, euro: euroNumbers) }
}

/// Kopia zapasowa (eksport/import) – wszystkie dane lokalne aplikacji.
struct BackupPayload: Codable {
    struct Favorite: Codable { let createdAt: Date; let main: [Int]; let euro: [Int]; let mode: String; let note: String }
    var appVersion: String
    var exportedAt: Date
    var draws: [Draw]
    var bets: [BetEntry]
    var wins: [WinEntry]
    var favorites: [Favorite]
    var learning: LearningState
}

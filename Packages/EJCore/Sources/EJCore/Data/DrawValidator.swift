import Foundation

public enum DrawValidationError: Error, Hashable, Sendable, CustomStringConvertible {
    case noRuleSet(DrawDay)
    case beforeFirstDraw(DrawDay)
    case inFuture(DrawDay)
    case wrongWeekday(DrawDay, Int)
    case wrongMainCount(Int)
    case wrongEuroCount(Int)
    case duplicateMain
    case duplicateEuro
    case mainOutOfRange(Int)
    case euroOutOfRange(Int, max: Int)
    case negativeJackpot

    public var description: String {
        switch self {
        case .noRuleSet(let d): return "Brak zasad gry dla dnia \(d)"
        case .beforeFirstDraw(let d): return "Data \(d) przed pierwszym losowaniem (2012-03-23)"
        case .inFuture(let d): return "Data \(d) w przyszłości"
        case .wrongWeekday(let d, let w): return "Dzień \(d) (dzień tygodnia \(w)) nie jest dniem losowania"
        case .wrongMainCount(let c): return "Oczekiwano 5 liczb głównych, jest \(c)"
        case .wrongEuroCount(let c): return "Oczekiwano 2 liczb dodatkowych, jest \(c)"
        case .duplicateMain: return "Powtórzone liczby główne"
        case .duplicateEuro: return "Powtórzone liczby dodatkowe"
        case .mainOutOfRange(let n): return "Liczba główna \(n) poza zakresem 1–50"
        case .euroOutOfRange(let n, let m): return "Liczba dodatkowa \(n) poza zakresem 1–\(m)"
        case .negativeJackpot: return "Ujemna kumulacja"
        }
    }
}

public enum DrawValidator {
    /// Waliduje losowanie względem zasad obowiązujących w dniu losowania.
    /// - Parameter strictWeekday: sprawdzanie dnia tygodnia (historycznie zdarzały się przesunięcia
    ///   świąteczne, dlatego przy imporcie zewnętrznym naruszenie jest ostrzeżeniem, a nie błędem).
    public static func validate(_ draw: Draw, today: DrawDay = DrawDay(date: Date()), strictWeekday: Bool = false) -> [DrawValidationError] {
        var errors: [DrawValidationError] = []
        if draw.day < RuleBook.firstDrawDay { errors.append(.beforeFirstDraw(draw.day)) }
        if draw.day > today { errors.append(.inFuture(draw.day)) }
        guard let rules = RuleBook.rules(for: draw.day) else {
            errors.append(.noRuleSet(draw.day))
            return errors
        }
        if strictWeekday && !rules.drawWeekdays.contains(draw.day.weekday) {
            errors.append(.wrongWeekday(draw.day, draw.day.weekday))
        }
        if draw.main.count != rules.mainCount { errors.append(.wrongMainCount(draw.main.count)) }
        if draw.euro.count != rules.euroCount { errors.append(.wrongEuroCount(draw.euro.count)) }
        if Set(draw.main).count != draw.main.count { errors.append(.duplicateMain) }
        if Set(draw.euro).count != draw.euro.count { errors.append(.duplicateEuro) }
        for n in draw.main where !(1...rules.mainMax).contains(n) { errors.append(.mainOutOfRange(n)) }
        for n in draw.euro where !(1...rules.euroMax).contains(n) { errors.append(.euroOutOfRange(n, max: rules.euroMax)) }
        if let j = draw.jackpot, j < 0 { errors.append(.negativeJackpot) }
        return errors
    }

    public static func isValid(_ draw: Draw, today: DrawDay = DrawDay(date: Date())) -> Bool {
        validate(draw, today: today).isEmpty
    }
}

/// Wynik scalania nowych rekordów z bazą.
public struct MergeReport {
    public var inserted: [Draw] = []
    public var updated: [Draw] = []
    public var unchanged: Int = 0
    public var rejected: [(Draw, [DrawValidationError])] = []
    /// Ten sam dzień, inne liczby – wymaga ręcznej weryfikacji, istniejący rekord pozostaje.
    public var conflicts: [(existing: Draw, incoming: Draw)] = []
    public var merged: [Draw] = []
    public init() {}
}

public enum DrawMerger {
    /// Scala rekordy: deduplikacja po dniu, walidacja, wykrywanie konfliktów.
    /// Metadane (numer losowania, kumulacja) są uzupełniane, ale liczby istniejącego rekordu nigdy nie są
    /// nadpisywane automatycznie.
    public static func merge(existing: [Draw], incoming: [Draw], today: DrawDay = DrawDay(date: Date())) -> MergeReport {
        var report = MergeReport()
        var byDay: [DrawDay: Draw] = [:]
        for d in existing { byDay[d.day] = d }
        var seenIncoming = Set<DrawDay>()
        for var d in incoming {
            let errs = DrawValidator.validate(d, today: today)
            if !errs.isEmpty { report.rejected.append((d, errs)); continue }
            if seenIncoming.contains(d.day) { continue }
            seenIncoming.insert(d.day)
            if let old = byDay[d.day] {
                if !old.sameNumbers(as: d) {
                    report.conflicts.append((old, d))
                    continue
                }
                var changed = false
                var upd = old
                if upd.drawNumber == nil, let n = d.drawNumber { upd.drawNumber = n; changed = true }
                if upd.jackpot == nil, let j = d.jackpot { upd.jackpot = j; upd.jackpotCurrency = d.jackpotCurrency; changed = true }
                if changed {
                    upd.updatedAt = Date()
                    byDay[d.day] = upd
                    report.updated.append(upd)
                } else {
                    report.unchanged += 1
                }
            } else {
                d.updatedAt = Date()
                byDay[d.day] = d
                report.inserted.append(d)
            }
        }
        report.merged = byDay.values.sorted { $0.day < $1.day }
        return report
    }

    /// Oczekiwane dni losowań między dwiema datami (włącznie) wg zasad danego okresu.
    public static func expectedDrawDays(from: DrawDay, to: DrawDay) -> [DrawDay] {
        var result: [DrawDay] = []
        var d = max(from, RuleBook.firstDrawDay)
        while d <= to {
            if let r = RuleBook.rules(for: d), r.drawWeekdays.contains(d.weekday) { result.append(d) }
            d = d.adding(days: 1)
        }
        return result
    }

    /// Brakujące dni losowań (luki w bazie). Uwaga: sporadyczne przesunięcia świąteczne mogą dawać
    /// fałszywe alarmy – rekord z dnia sąsiedniego (±2 dni) uznaje się za pokrycie.
    public static func missingDays(in draws: [Draw], upTo: DrawDay) -> [DrawDay] {
        guard let first = draws.map(\.day).min() else { return [] }
        let have = Set(draws.map(\.day))
        return expectedDrawDays(from: first, to: upTo).filter { day in
            !(-2...2).contains { have.contains(day.adding(days: $0)) }
        }
    }
}

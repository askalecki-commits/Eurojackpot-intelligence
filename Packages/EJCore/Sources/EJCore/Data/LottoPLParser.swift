import Foundation

/// Parser odpowiedzi oficjalnego API Totalizatora Sportowego (developers.lotto.pl).
///
/// Stan weryfikacji (2026-12-10):
/// - Portal https://developers.lotto.pl/ potwierdza: bazowy URL `https://developers.lotto.pl`,
///   uwierzytelnienie nagłówkiem `secret` (klucz wydawany bezpłatnie po kontakcie z LOTTO),
///   ścieżki z prefiksem `/api/open/v1/lotteries/draw-results`.
/// - Nazwy pól (`items`, `results`, `drawDate`, `drawSystemId`, `gameType`, `resultsJson`,
///   `specialResults`) pochodzą z otwartego kodu klienta publicznego API lotto.pl (Kodi add-on).
/// - Publiczne `www.lotto.pl/api/...` jest zablokowane w robots.txt – aplikacja go NIE używa.
///
/// Parser jest celowo tolerancyjny: przeszukuje cały dokument JSON i rozpoznaje obiekty wyniku
/// EuroJackpot niezależnie od zagnieżdżenia, aby drobne różnice schematu nie psuły importu.
public enum LottoPLParser {
    public static let sourceName = "developers.lotto.pl"

    public static func parse(_ data: Data) throws -> [Draw] {
        let json = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        var found: [Draw] = []
        walk(json, inheritedDate: nil, inheritedNumber: nil, into: &found)
        // deduplikacja po dniu
        var byDay: [DrawDay: Draw] = [:]
        for d in found where byDay[d.day] == nil { byDay[d.day] = d }
        return byDay.values.sorted { $0.day < $1.day }
    }

    private static func isEuroJackpot(_ s: String?) -> Bool {
        guard let s = s?.lowercased() else { return false }
        return s.replacingOccurrences(of: "_", with: "").replacingOccurrences(of: " ", with: "") == "eurojackpot"
    }

    private static func ints(_ any: Any?) -> [Int]? {
        if let a = any as? [Int] { return a }
        if let a = any as? [NSNumber] { return a.map { $0.intValue } }
        if let a = any as? [Any] {
            let r = a.compactMap { v -> Int? in
                if let i = v as? Int { return i }
                if let s = v as? String { return Int(s) }
                if let n = v as? NSNumber { return n.intValue }
                return nil
            }
            return r.count == a.count ? r : nil
        }
        if let s = any as? String { // "1,2,3,4,5"
            let r = s.split(whereSeparator: { ", ;".contains($0) }).compactMap { Int($0) }
            return r.isEmpty ? nil : r
        }
        return nil
    }

    private static func walk(_ node: Any, inheritedDate: String?, inheritedNumber: Int?, into out: inout [Draw]) {
        if let arr = node as? [Any] {
            for x in arr { walk(x, inheritedDate: inheritedDate, inheritedNumber: inheritedNumber, into: &out) }
            return
        }
        guard let obj = node as? [String: Any] else { return }
        let date = (obj["drawDate"] as? String) ?? inheritedDate
        let number = (obj["drawSystemId"] as? Int) ?? (obj["drawSystemId"] as? NSNumber)?.intValue ?? inheritedNumber
        if isEuroJackpot(obj["gameType"] as? String),
           let main = ints(obj["resultsJson"]), let euro = ints(obj["specialResults"]),
           main.count == 5, euro.count == 2,
           let ds = date, let day = DrawDay(ds) {
            let jackpot = (obj["jackpot"] as? Double) ?? (obj["jackpotValue"] as? Double)
            out.append(Draw(day: day, drawNumber: number, main: main, euro: euro,
                            jackpot: jackpot, jackpotCurrency: jackpot == nil ? nil : "PLN", source: sourceName))
        }
        for (_, v) in obj where v is [Any] || v is [String: Any] {
            walk(v, inheritedDate: date, inheritedNumber: number, into: &out)
        }
    }
}

/// Konfiguracja punktów końcowych API – szablony edytowalne w Ustawieniach (zaawansowane),
/// aby ewentualną zmianę ścieżki w API można było poprawić bez aktualizacji aplikacji.
public struct LottoAPIConfiguration: Codable, Hashable, Sendable {
    public var baseURL: String
    /// Szablon zapytania o wyniki jednego dnia. Zmienna: {date} (dla zgodności także {index}, {size}).
    public var historyPathTemplate: String
    public var pageSize: Int

    public init(baseURL: String = "https://developers.lotto.pl",
                historyPathTemplate: String = LottoAPIConfiguration.defaultTemplate,
                pageSize: Int = 100) {
        self.baseURL = baseURL
        self.historyPathTemplate = historyPathTemplate
        self.pageSize = pageSize
    }

    /// Ścieżka z oficjalnej specyfikacji OpenAPI (sprawdzona 2026-12-11): wyniki JEDNEGO dnia dla danej gry.
    /// API nie ma zapytania o zakres dat – historię pobiera się dzień po dniu (tylko dni losowań).
    public static let defaultTemplate = "/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot&drawDate={date}&index=1&size=10&sort=drawDate&order=DESC"
    /// Wcześniejszy domyślny szablon (zakładał stronicowanie historii) – zapisane ustawienia są migrowane.
    public static let legacyTemplates = ["/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot&drawDate={date}&index={index}&size={size}&sort=DrawSystemId&order=DESC"]

    public func migrated() -> LottoAPIConfiguration {
        var c = self
        if c.historyPathTemplate.isEmpty || Self.legacyTemplates.contains(c.historyPathTemplate) { c.historyPathTemplate = Self.defaultTemplate }
        return c
    }

    /// Adres zapytania o wyniki z danego dnia losowania.
    public func url(for day: DrawDay) -> URL? { historyURL(index: 1, untilDay: day) }

    public func historyURL(index: Int, untilDay: DrawDay) -> URL? {
        let path = historyPathTemplate
            .replacingOccurrences(of: "{index}", with: String(index))
            .replacingOccurrences(of: "{size}", with: "10")
            .replacingOccurrences(of: "{date}", with: untilDay.iso)
        guard baseURL.hasPrefix("https://") else { return nil } // tylko szyfrowane połączenia
        return URL(string: baseURL + path)
    }
}

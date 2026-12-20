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
///
/// Zgodnie ze specyfikacją „LOTTO OpenAPI v1.0”, tag „Wyniki” (sprawdzona 2026-12-17):
/// - `by-gametype?game=…&index=&size=&sort=&order=` – pełna historia gry, stronicowana (Pagination{totalRows, items}).
///   Uwaga: parametr nazywa się `game`, nie `gameType`; `sort` to właściwość elementu w camelCase (`drawDate`).
/// - `last-results-per-game?gameType=EuroJackpot` – ostatnie losowanie.
/// - Klucz: nagłówek `secret` (securityScheme) oraz `Authorization: secret: <klucz>` (parametr operacji) – wysyłamy oba.
/// - Odpowiedzi nie zawierają kwot kumulacji ani wygranych.
public struct LottoAPIConfiguration: Codable, Hashable, Sendable {
    public var baseURL: String
    /// Szablon strony historii. Zmienne: {index} (od 1), {size}.
    public var historyPathTemplate: String
    /// Szablon zapytania o ostatnie losowanie (opcjonalny dla zgodności z zapisanymi ustawieniami).
    public var latestPathTemplate: String?
    /// Plik wyników bez klucza (GitHub Pages, aktualizowany przez GitHub Actions z archiwum LOTTO Bayern).
    public var feedURL: String?
    public var pageSize: Int

    public init(baseURL: String = "https://developers.lotto.pl",
                historyPathTemplate: String = LottoAPIConfiguration.defaultTemplate,
                latestPathTemplate: String? = LottoAPIConfiguration.defaultLatestTemplate,
                pageSize: Int = 100) {
        self.baseURL = baseURL
        self.historyPathTemplate = historyPathTemplate
        self.latestPathTemplate = latestPathTemplate
        self.feedURL = FeedParser.defaultURL
        self.pageSize = pageSize
    }

    public static let defaultTemplate = "/api/open/v1/lotteries/draw-results/by-gametype?game=EuroJackpot&index={index}&size={size}&sort=drawDate&order=DESC"
    public static let defaultLatestTemplate = "/api/open/v1/lotteries/draw-results/last-results-per-game?gameType=EuroJackpot"
    /// Wcześniejsze domyślne szablony – zapisane ustawienia są migrowane.
    public static let legacyTemplates = [
        "/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot&drawDate={date}&index={index}&size={size}&sort=DrawSystemId&order=DESC",
        "/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot&drawDate={date}&index=1&size=10&sort=drawDate&order=DESC",
    ]

    public func migrated() -> LottoAPIConfiguration {
        var c = self
        if c.historyPathTemplate.isEmpty || Self.legacyTemplates.contains(c.historyPathTemplate) { c.historyPathTemplate = Self.defaultTemplate }
        if (c.latestPathTemplate ?? "").isEmpty { c.latestPathTemplate = Self.defaultLatestTemplate }
        if c.pageSize <= 0 { c.pageSize = 100 }
        if c.feedURL == nil { c.feedURL = FeedParser.defaultURL }
        return c
    }

    public func historyURL(index: Int, untilDay: DrawDay = DrawDay(date: Date())) -> URL? {
        let path = historyPathTemplate
            .replacingOccurrences(of: "{index}", with: String(index))
            .replacingOccurrences(of: "{size}", with: String(pageSize))
            .replacingOccurrences(of: "{date}", with: untilDay.iso)
        return url(path)
    }

    public func latestURL() -> URL? { latestPathTemplate.flatMap { url($0) } }

    public func feed() -> URL? {
        guard let f = feedURL, f.hasPrefix("https://") else { return nil }
        return URL(string: f)
    }

    private func url(_ path: String) -> URL? {
        guard baseURL.hasPrefix("https://") else { return nil } // tylko szyfrowane połączenia
        return URL(string: baseURL + path)
    }

    /// Nagłówki uwierzytelnienia (oba warianty ze specyfikacji).
    public static func authHeaders(key: String) -> [String: String] {
        ["secret": key, "Authorization": "secret: \(key)", "accept": "application/json"]
    }
}

public enum LottoAPIFetchError: Error, Equatable, Sendable {
    case badURL, invalidKey, http(Int)
}

/// Logika pobierania niezależna od sieci (transport wstrzykiwany – testowalna w `swift test`).
public enum LottoHistoryFetcher {
    /// Transport: URL → (kod HTTP, treść).
    public typealias Transport = @Sendable (URL) async throws -> (Int, Data)

    /// - `knownLatest` != nil: najpierw `last-results-per-game`; brak luki → koniec, inaczej strony historii do `knownLatest`.
    /// - `knownLatest` == nil: pełna historia stronami (`by-gametype`, sort drawDate DESC) do końca listy.
    public static func fetch(config: LottoAPIConfiguration, knownLatest: DrawDay?, maxPages: Int = 40,
                             transport: Transport) async throws -> [Draw] {
        let config = config.migrated()
        var all: [DrawDay: Draw] = [:]
        if let known = knownLatest, let latestURL = config.latestURL() {
            let page = try await get(latestURL, transport) ?? []
            guard let top = page.last, top.day > known else { return [] }
            for d in page { all[d.day] = d }
            if DrawMerger.expectedDrawDays(from: known.adding(days: 1), to: top.day).count <= 1 {
                return all.values.sorted { $0.day < $1.day }
            }
        }
        for index in 1...maxPages {
            try Task.checkCancellation()
            guard let url = config.historyURL(index: index) else { throw LottoAPIFetchError.badURL }
            let (status, data) = try await transport(url)
            try check(status)
            if status == 404 { break }
            let page = try LottoPLParser.parse(data)
            let fresh = page.filter { all[$0.day] == nil }
            for d in page { all[d.day] = d }
            if page.isEmpty || fresh.isEmpty { break }
            if let known = knownLatest, let oldest = page.first, oldest.day <= known { break }
            if let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if (meta["showMorePossible"] as? Bool) == false { break }
                if let total = meta["totalRows"] as? Int, index * config.pageSize >= total { break }
            }
        }
        return all.values.filter { knownLatest == nil || $0.day > knownLatest! }.sorted { $0.day < $1.day }
    }

    private static func check(_ status: Int) throws {
        if status == 401 || status == 403 { throw LottoAPIFetchError.invalidKey }
        if status != 404 && !(200..<300).contains(status) { throw LottoAPIFetchError.http(status) }
    }

    private static func get(_ url: URL, _ transport: Transport) async throws -> [Draw]? {
        let (status, data) = try await transport(url)
        try check(status)
        return status == 404 ? nil : try LottoPLParser.parse(data)
    }
}

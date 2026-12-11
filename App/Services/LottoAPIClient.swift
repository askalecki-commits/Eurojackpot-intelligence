import Foundation
import EJCore

enum LottoAPIError: LocalizedError {
    case missingKey, invalidKey, http(Int), badURL, network(String)
    var errorDescription: String? {
        switch self {
        case .missingKey: return L("api.error.missingKey")
        case .invalidKey: return L("api.error.invalidKey")
        case .http(let c): return L("api.error.http", c)
        case .badURL: return L("api.error.badURL")
        case .network(let m): return m
        }
    }
}

/// Klient oficjalnego API Totalizatora Sportowego (developers.lotto.pl).
/// Wyłącznie HTTPS (ATS + TLS ≥ 1.2), sesja efemeryczna bez cache i cookies.
/// Klucz API pochodzi z pęku kluczy (Keychain) – nigdy nie jest zapisany w kodzie.
struct LottoAPIClient {
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": "EuroJackpotIntelligence/1.0 (iOS)"]
        return URLSession(configuration: c)
    }()

    /// Pobiera wyniki dzień po dniu (API zwraca wyłącznie wyniki wskazanego dnia), od najnowszego dnia losowania wstecz
    /// do `knownLatest` (wyłącznie). Bez danych w bazie pobiera całe archiwum API i kończy po `emptyStreak` kolejnych
    /// pustych dniach (początek archiwum). HTTP 429/5xx: do 3 ponowień z rosnącym opóźnieniem.
    func fetch(config: LottoAPIConfiguration, apiKey: String?, knownLatest: DrawDay?, maxRequests: Int = 2000,
               emptyStreak: Int = 12, delay: Duration = .milliseconds(150)) async throws -> [Draw] {
        guard let key = apiKey, !key.isEmpty else { throw LottoAPIError.missingKey }
        let config = config.migrated()
        let today = DrawDay(date: Date())
        let from = knownLatest.map { $0.adding(days: 1) } ?? RuleBook.firstDrawDay
        let days = Array(DrawValidator.expectedDrawDays(from: from, to: today).reversed().prefix(maxRequests))
        var all: [DrawDay: Draw] = [:]
        var empty = 0
        for day in days {
            try Task.checkCancellation()
            guard let url = config.url(for: day) else { throw LottoAPIError.badURL }
            var req = URLRequest(url: url)
            req.setValue(key, forHTTPHeaderField: "secret")
            req.setValue("application/json", forHTTPHeaderField: "accept")
            let (data, http) = try await send(req)
            if http.statusCode == 401 || http.statusCode == 403 { throw LottoAPIError.invalidKey }
            var page: [Draw] = []
            if (200..<300).contains(http.statusCode) { page = try LottoPLParser.parse(data) }
            else if http.statusCode != 404 { throw LottoAPIError.http(http.statusCode) }
            for d in page { all[d.day] = d }
            empty = page.isEmpty ? empty + 1 : 0
            if empty >= emptyStreak { break }
            try await Task.sleep(for: delay)
        }
        return all.values.sorted { $0.day < $1.day }
    }

    private func send(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        while true {
            let (data, response): (Data, URLResponse)
            do { (data, response) = try await session.data(for: req) }
            catch { throw LottoAPIError.network(error.localizedDescription) }
            guard let http = response as? HTTPURLResponse else { throw LottoAPIError.http(-1) }
            if (http.statusCode == 429 || http.statusCode >= 500) && attempt < 3 {
                attempt += 1
                try await Task.sleep(for: .seconds(1 << attempt))
                continue
            }
            return (data, http)
        }
    }
}

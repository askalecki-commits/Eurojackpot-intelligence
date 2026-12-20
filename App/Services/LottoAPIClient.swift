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

    /// Pobiera wyniki z oficjalnego API (logika w `LottoHistoryFetcher`, EJCore): bez danych – pełna historia
    /// stronami (`by-gametype`); z danymi – szybkie `last-results-per-game` i ewentualne dociągnięcie luki.
    func fetch(config: LottoAPIConfiguration, apiKey: String?, knownLatest: DrawDay?, maxPages: Int = 40) async throws -> [Draw] {
        guard let key = apiKey, !key.isEmpty else { throw LottoAPIError.missingKey }
        let session = self.session
        do {
            return try await LottoHistoryFetcher.fetch(config: config, knownLatest: knownLatest, maxPages: maxPages) { url in
                var req = URLRequest(url: url)
                for (k, v) in LottoAPIConfiguration.authHeaders(key: key) { req.setValue(v, forHTTPHeaderField: k) }
                return try await Self.send(req, session: session)
            }
        } catch let e as LottoAPIFetchError {
            switch e {
            case .badURL: throw LottoAPIError.badURL
            case .invalidKey: throw LottoAPIError.invalidKey
            case .http(let c): throw LottoAPIError.http(c)
            }
        }
    }

    /// Plik wyników bez klucza (GitHub Pages). Nie wymaga klucza API LOTTO.
    func fetchFeed(config: LottoAPIConfiguration) async throws -> [Draw] {
        guard let url = config.migrated().feed() else { throw LottoAPIError.badURL }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (status, data) = try await Self.send(req, session: session)
        guard (200..<300).contains(status) else { throw LottoAPIError.http(status) }
        return try FeedParser.parse(data)
    }

    /// HTTP 429/5xx: do 3 ponowień z rosnącym opóźnieniem.
    private static func send(_ req: URLRequest, session: URLSession) async throws -> (Int, Data) {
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
            return (http.statusCode, data)
        }
    }
}

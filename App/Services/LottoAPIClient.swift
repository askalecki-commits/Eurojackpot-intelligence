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

    /// Pobiera wyniki stronami od najnowszych; przerywa po napotkaniu losowania już obecnego w bazie
    /// (`knownLatest`) lub pierwszego losowania z 2012 r.
    func fetch(config: LottoAPIConfiguration, apiKey: String?, knownLatest: DrawDay?, maxPages: Int = 40) async throws -> [Draw] {
        guard let key = apiKey, !key.isEmpty else { throw LottoAPIError.missingKey }
        var all: [DrawDay: Draw] = [:]
        let today = DrawDay(date: Date())
        for index in 1...maxPages {
            try Task.checkCancellation()
            guard let url = config.historyURL(index: index, untilDay: today) else { throw LottoAPIError.badURL }
            var req = URLRequest(url: url)
            req.setValue(key, forHTTPHeaderField: "secret")
            req.setValue("application/json", forHTTPHeaderField: "accept")
            let (data, response): (Data, URLResponse)
            do { (data, response) = try await session.data(for: req) }
            catch { throw LottoAPIError.network(error.localizedDescription) }
            guard let http = response as? HTTPURLResponse else { throw LottoAPIError.http(-1) }
            if http.statusCode == 401 || http.statusCode == 403 { throw LottoAPIError.invalidKey }
            guard (200..<300).contains(http.statusCode) else { throw LottoAPIError.http(http.statusCode) }
            let page = try LottoPLParser.parse(data)
            if page.isEmpty { break }
            let newOnes = page.filter { all[$0.day] == nil }
            for d in page { all[d.day] = d }
            if newOnes.isEmpty { break }
            if let known = knownLatest, page.contains(where: { $0.day <= known }) { break }
            if page.contains(where: { $0.day <= RuleBook.firstDrawDay }) { break }
        }
        return all.values.sorted { $0.day < $1.day }
    }
}

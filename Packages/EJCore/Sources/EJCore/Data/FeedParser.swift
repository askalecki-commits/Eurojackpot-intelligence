import Foundation

/// Plik wyników publikowany przez GitHub Actions razem z PWA (`pwa/data/draws.json`):
/// `{"format":"eurojackpot-intelligence/draws","source":…,"draws":[{"date":"RRRR-MM-DD","number":…,"main":[…],"euro":[…],"source":…}]}`.
/// Źródło danych bez klucza: oficjalne archiwum LOTTO Bayern (oraz API LOTTO, jeśli w repozytorium jest klucz).
public enum FeedParser {
    public static let defaultURL = "https://askalecki-commits.github.io/Eurojackpot-intelligence/data/draws.json"

    public static func parse(_ data: Data) throws -> [Draw] {
        let json = try JSONSerialization.jsonObject(with: data)
        let list: [Any]
        if let obj = json as? [String: Any], let d = obj["draws"] as? [Any] { list = d }
        else if let arr = json as? [Any] { list = arr }
        else { return [] }
        var out: [Draw] = []
        for case let item as [String: Any] in list {
            guard let ds = (item["date"] as? String) ?? (item["day"] as? String), let day = DrawDay(String(ds.prefix(10))),
                  let main = (item["main"] as? [NSNumber])?.map(\.intValue), let euro = (item["euro"] as? [NSNumber])?.map(\.intValue)
            else { continue }
            let number = (item["number"] as? NSNumber)?.intValue ?? (item["drawNumber"] as? NSNumber)?.intValue
            let jackpot = (item["jackpot"] as? NSNumber)?.doubleValue
            out.append(Draw(day: day, drawNumber: number, main: main, euro: euro, jackpot: jackpot,
                            jackpotCurrency: item["currency"] as? String, source: (item["source"] as? String) ?? "feed"))
        }
        return out.sorted { $0.day < $1.day }
    }
}

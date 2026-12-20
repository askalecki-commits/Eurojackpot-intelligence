import XCTest
@testable import EJCore

/// Atrapa API zgodna ze specyfikacją LOTTO OpenAPI v1.0 (tag „Wyniki”): Pagination{totalRows, showMorePossible,
/// items[DrawResultsGrouped{results[ListItemModel]}]} oraz tablica DrawResultsGrouped dla last-results-per-game.
final class LottoFetcherTests: XCTestCase {
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [URL] = []
        func add(_ u: URL) { lock.lock(); items.append(u); lock.unlock() }
        var all: [URL] { lock.lock(); defer { lock.unlock() }; return items }
    }

    private func group(_ d: Draw) -> [String: Any] {
        let date = d.day.iso + "T20:00:00Z"
        return ["drawSystemId": d.drawNumber ?? 0, "drawDate": date, "gameType": "EuroJackpot", "showSpecialResults": true,
                "isNewEuroJackpotDraw": d.day.iso >= "2022-03-25",
                "results": [["drawDate": date, "drawSystemId": d.drawNumber ?? 0, "gameType": "EuroJackpot",
                             "resultsJson": d.main, "specialResults": d.euro]]]
    }

    private func mock(_ draws: [Draw], log: Log) -> LottoHistoryFetcher.Transport {
        let sorted = draws.sorted { $0.day > $1.day }
        let groups = sorted.map(group)
        return { url in
            log.add(url)
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            if comps.path.hasSuffix("/last-results-per-game") {
                return (200, try JSONSerialization.data(withJSONObject: [groups[0]]))
            }
            XCTAssertEqual(comps.path, "/api/open/v1/lotteries/draw-results/by-gametype")
            XCTAssertEqual(q["game"], "EuroJackpot")
            let index = Int(q["index"]!)!, size = Int(q["size"]!)!
            let slice = Array(groups.dropFirst((index - 1) * size).prefix(size))
            let body: [String: Any] = ["code": 200, "totalRows": groups.count, "showMorePossible": index * size < groups.count, "items": slice]
            return (200, try JSONSerialization.data(withJSONObject: body))
        }
    }

    private func numbered(_ n: Int) -> [Draw] {
        Synthetic.draws(count: n, start: DrawDay("2023-01-03")!).enumerated().map { i, d in
            Draw(day: d.day, drawNumber: i + 1, main: d.main, euro: d.euro, source: "test")
        }
    }

    func testFullHistoryIsPaged() async throws {
        let src = numbered(250), log = Log()
        let got = try await LottoHistoryFetcher.fetch(config: LottoAPIConfiguration(), knownLatest: nil, transport: mock(src, log: log))
        XCTAssertEqual(got.map(\.day), src.map(\.day).sorted())
        XCTAssertEqual(log.all.count, 3)
    }

    func testQuickRefreshAndGap() async throws {
        let src = numbered(40).sorted { $0.day < $1.day }
        var log = Log()
        let one = try await LottoHistoryFetcher.fetch(config: LottoAPIConfiguration(), knownLatest: src[src.count - 2].day, transport: mock(src, log: log))
        XCTAssertEqual(one.map(\.day), [src.last!.day])
        XCTAssertEqual(log.all.count, 1)
        log = Log()
        let none = try await LottoHistoryFetcher.fetch(config: LottoAPIConfiguration(), knownLatest: src.last!.day, transport: mock(src, log: log))
        XCTAssertTrue(none.isEmpty)
        log = Log()
        var small = LottoAPIConfiguration(); small.pageSize = 3
        let gap = try await LottoHistoryFetcher.fetch(config: small, knownLatest: src[src.count - 5].day, transport: mock(src, log: log))
        XCTAssertEqual(gap.map(\.day), src.suffix(4).map(\.day))
    }

    func testRejectedKey() async {
        do {
            _ = try await LottoHistoryFetcher.fetch(config: LottoAPIConfiguration(), knownLatest: nil) { _ in (401, Data()) }
            XCTFail("oczekiwano błędu")
        } catch { XCTAssertEqual(error as? LottoAPIFetchError, .invalidKey) }
    }
}

final class FeedParserTests: XCTestCase {
    func testParsesPublishedFeed() throws {
        let json = """
        {"format":"eurojackpot-intelligence/draws","version":1,"source":"LOTTO Bayern – archiwum Eurojackpot","draws":[
         {"date":"2026-12-15","number":null,"main":[2,15,17,27,33],"euro":[2,9],"ruleSetId":"EJ-2022","jackpot":null,"currency":null,"source":"LOTTO Bayern – archiwum Eurojackpot"},
         {"date":"2026-12-18","number":null,"main":[2,17,26,40,46],"euro":[4,6],"source":"LOTTO Bayern – archiwum Eurojackpot"},
         {"date":"zła","main":[1],"euro":[1]}]}
        """
        let draws = try FeedParser.parse(Data(json.utf8))
        XCTAssertEqual(draws.map(\.day.iso), ["2026-12-15", "2026-12-18"])
        XCTAssertEqual(draws[1].main, [2, 17, 26, 40, 46])
        XCTAssertEqual(draws[1].euro, [4, 6])
        XCTAssertNil(draws[0].drawNumber)
    }
}

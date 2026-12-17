import XCTest
@testable import EuroJackpotIntelligence
import EJCore

@MainActor
final class AppTests: XCTestCase {
    func testLocalizationBundlesContainAllKeys() throws {
        for lang in ["pl", "en"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: lang, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in ["tab.dashboard", "generator.jackpotProbability", "disclaimer.short", "learning.deep"] {
                let v = NSLocalizedString(key, bundle: bundle, comment: "")
                XCTAssertNotEqual(v, key, "\(lang): brak \(key)")
            }
        }
    }

    func testGeneratorCellCycle() {
        let vm = GeneratorViewModel()
        vm.cycle(7, euro: false)
        XCTAssertEqual(vm.set(.locked, in: false), [7])
        vm.cycle(7, euro: false)
        XCTAssertEqual(vm.set(.excluded, in: false), [7])
        vm.cycle(7, euro: false)
        XCTAssertTrue(vm.set(.excluded, in: false).isEmpty)
    }

    func testGeneratorProducesRequestedCount() {
        let vm = GeneratorViewModel()
        vm.count = 4
        var rng = Xoshiro256(seed: 1)
        var day = DrawDay("2024-01-02")!
        var draws: [Draw] = []
        while draws.count < 120 {
            if RuleBook.current.drawWeekdays.contains(day.weekday) {
                draws.append(Draw(day: day, main: Sampling.uniformSubset(k: 5, of: 50, using: &rng),
                                  euro: Sampling.uniformSubset(k: 2, of: 12, using: &rng), source: "test"))
            }
            day = day.adding(days: 1)
        }
        vm.generate(draws: draws, registry: ModelRegistry.bootstrap())
        XCTAssertEqual(vm.results.count, 4)
        XCTAssertNil(vm.error)
    }

    func testBackupPayloadRoundTrip() throws {
        let payload = BackupPayload(appVersion: "1.0", exportedAt: Date(), draws: [], bets: [BetEntry(date: Date(), lines: 2, costPerLine: 12.5)],
                                    wins: [], favorites: [], learning: LearningState())
        let data = try DrawCodec.encoder().encode(payload)
        let back = try DrawCodec.decoder().decode(BackupPayload.self, from: data)
        XCTAssertEqual(back.bets.first?.totalCost, 25)
        XCTAssertEqual(back.learning.registry.champion.family, .uniform)
    }

    func testAPIConfigurationRejectsPlainHTTP() {
        var c = LottoAPIConfiguration()
        XCTAssertNotNil(c.historyURL(index: 1, untilDay: DrawDay("2026-12-10")!))
        c.baseURL = "http://developers.lotto.pl"
        XCTAssertNil(c.historyURL(index: 1, untilDay: DrawDay("2026-12-10")!))
    }

    func testAPIConfigurationMatchesOfficialSpec() throws {
        let c = LottoAPIConfiguration()
        let url = try XCTUnwrap(c.historyURL(index: 2))
        let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(comps.host, "developers.lotto.pl")
        XCTAssertEqual(comps.path, "/api/open/v1/lotteries/draw-results/by-gametype")
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["game"], "EuroJackpot")
        XCTAssertEqual(q["index"], "2"); XCTAssertEqual(q["size"], "100")
        XCTAssertEqual(q["sort"], "drawDate"); XCTAssertEqual(q["order"], "DESC")
        XCTAssertEqual(c.latestURL()?.path, "/api/open/v1/lotteries/draw-results/last-results-per-game")
        var legacy = LottoAPIConfiguration()
        legacy.historyPathTemplate = LottoAPIConfiguration.legacyTemplates[0]
        legacy.latestPathTemplate = nil
        XCTAssertEqual(legacy.migrated().historyPathTemplate, LottoAPIConfiguration.defaultTemplate)
        XCTAssertEqual(legacy.migrated().latestPathTemplate, LottoAPIConfiguration.defaultLatestTemplate)
        XCTAssertEqual(LottoAPIConfiguration.authHeaders(key: "K")["Authorization"], "secret: K")
    }
}

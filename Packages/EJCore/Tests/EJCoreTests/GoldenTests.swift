import XCTest
@testable import EJCore

/// Zgodność implementacji Swift z wartościami referencyjnymi z Pythona/SciPy (pwa/tests/fixtures/golden.json).
/// Ten sam plik sprawdza też silnik PWA (JavaScript) – trzy implementacje liczą identycznie.
final class GoldenTests: XCTestCase {
    struct Fixture: Decodable { let date: String; let main: [Int]; let euro: [Int] }

    private func repoFile(_ rel: String) throws -> Data {
        // …/Packages/EJCore/Tests/EJCoreTests/GoldenTests.swift → katalog główny repozytorium
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        let file = url.appendingPathComponent(rel)
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Brak pliku \(rel) (uruchom z repozytorium)") }
        return try Data(contentsOf: file)
    }

    private func load() throws -> (draws: [Draw], golden: [String: Any]) {
        let fx = try JSONDecoder().decode([Fixture].self, from: repoFile("pwa/tests/fixtures/synthetic_draws.json"))
        let draws = fx.map { Draw(day: DrawDay($0.date)!, main: $0.main, euro: $0.euro, source: "golden") }
        let golden = try JSONSerialization.jsonObject(with: repoFile("pwa/tests/fixtures/golden.json")) as! [String: Any]
        return (draws, golden)
    }

    func testSpecialFunctionsMatchSciPy() throws {
        let g = try load().golden["special"] as! [String: Any]
        for row in g["chi2_sf"] as! [[Double]] {
            XCTAssertEqual(SpecialFunctions.chiSquareSF(row[0], df: row[1]), row[2], accuracy: 1e-9 + 1e-7 * row[2])
        }
        for row in g["t_two_sided"] as! [[Double]] {
            XCTAssertEqual(SpecialFunctions.studentTTwoSidedP(row[0], df: row[1]), row[2], accuracy: 1e-9)
        }
        for row in g["normal_quantile"] as! [[Double]] {
            XCTAssertEqual(SpecialFunctions.normalQuantile(row[0]), row[1], accuracy: 2e-9 * max(1, abs(row[1])))
        }
        let input = g["holm_input"] as! [Double]
        let holm = MultipleTesting.adjust(input, method: .holm), bh = MultipleTesting.adjust(input, method: .benjaminiHochberg)
        for (i, v) in (g["holm"] as! [Double]).enumerated() { XCTAssertEqual(holm[i], v, accuracy: 1e-12) }
        for (i, v) in (g["bh"] as! [Double]).enumerated() { XCTAssertEqual(bh[i], v, accuracy: 1e-12) }
    }

    func testFrequencyMatchesPython() throws {
        let (draws, golden) = try load()
        let g = golden["frequency_main"] as! [String: Any]
        let f = FrequencyAnalysis.main(draws)
        XCTAssertEqual(f.numbers.map(\.count), Array((g["counts"] as! [Int]).dropFirst(0)))
        XCTAssertEqual(f.chiSquare, g["chi2_corrected"] as! Double, accuracy: 1e-9)
        XCTAssertEqual(f.pValue, g["p"] as! Double, accuracy: 1e-9)
    }

    func testModelsMatchPython() throws {
        let (draws, golden) = try load()
        let g = golden["models_main"] as! [String: [Double]]
        let rules = RuleBook.rules(for: draws.last!.day)!
        func check(_ m: PredictiveModel, _ key: String) {
            let d = m.distribution(history: draws, rules: rules).main
            for (i, v) in g[key]!.enumerated() { XCTAssertEqual(d[i], v, accuracy: 1e-10, "\(key)[\(i)]") }
        }
        check(FrequencyModel(), "frequency_alpha20")
        check(EWMAModel(), "ewma_hl30_alpha10")
        check(BayesianModel(), "bayesian_min50")
        check(CooccurrenceModel(), "markov_alpha50")
    }
}

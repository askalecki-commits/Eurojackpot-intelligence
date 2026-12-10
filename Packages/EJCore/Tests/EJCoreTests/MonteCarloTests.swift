import XCTest
@testable import EJCore

final class MonteCarloTests: XCTestCase {
    func testMonteCarloMatchesTheory() async {
        let history = Synthetic.draws(count: 300, seed: 4)
        let report = await MonteCarlo.run(strategies: [("Random", UniformModel()), ("Frequency", FrequencyModel())],
                                          history: history, config: MonteCarloConfig(simulations: 20_000, chunks: 4))
        XCTAssertEqual(report.results.count, 2)
        for r in report.results {
            XCTAssertEqual(r.tickets, 20_000)
            XCTAssertEqual(r.meanMainHits, 0.5, accuracy: 0.03)
            XCTAssertGreaterThan(r.pValueVsTheory, 0.0001)
        }
    }
}

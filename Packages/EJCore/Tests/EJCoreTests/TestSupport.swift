import Foundation
@testable import EJCore

/// SYNTETYCZNE losowania – wyłącznie do testów jednostkowych (nigdy nie trafiają do aplikacji).
enum Synthetic {
    static func draws(count: Int, seed: UInt64 = 1, start: DrawDay = RuleBook.firstDrawDay) -> [Draw] {
        var rng = Xoshiro256(seed: seed)
        var out: [Draw] = []
        var day = start
        while out.count < count {
            if let r = RuleBook.rules(for: day), r.drawWeekdays.contains(day.weekday) {
                out.append(Draw(day: day, main: Sampling.uniformSubset(k: 5, of: 50, using: &rng),
                                euro: Sampling.uniformSubset(k: 2, of: r.euroMax, using: &rng), source: "synthetic-test"))
            }
            day = day.adding(days: 1)
        }
        return out
    }

    static var farFuture: DrawDay { DrawDay("2099-12-31")! }
}

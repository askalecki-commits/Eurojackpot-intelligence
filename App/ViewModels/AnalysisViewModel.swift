import Foundation
import EJCore

@MainActor
@Observable
final class AnalysisViewModel {
    enum Section: String, CaseIterable, Identifiable {
        case frequency, hotCold, cooccurrence, structure, randomness
        var id: String { rawValue }
        var title: String { L("analysis.\(rawValue)") }
    }

    var section: Section = .frequency
    var window: Int? = nil          // nil = cała historia
    var euroEraId: String = RuleBook.current.id
    var hotWindow: Int = 25

    private(set) var frequency: FrequencyReport?
    private(set) var euroFrequency: FrequencyReport?
    private(set) var hotCold: HotColdReport?
    private(set) var cooccurrence: CooccurrenceReport?
    private(set) var structure: StructureReport?
    private(set) var randomness: RandomnessReport?
    private(set) var isComputing = false
    private var computedFor = ""

    func compute(draws: [Draw]) async {
        let key = "\(draws.count)-\(draws.last?.day.iso ?? "")-\(window ?? 0)-\(euroEraId)-\(hotWindow)"
        guard key != computedFor, !draws.isEmpty else { return }
        isComputing = true
        let w = window, era = RuleBook.rules(id: euroEraId) ?? RuleBook.current, hw = hotWindow
        let result = await Task.detached(priority: .userInitiated) {
            (FrequencyAnalysis.main(draws, lastN: w),
             FrequencyAnalysis.euro(draws, ruleSet: era, lastN: w),
             HotColdAnalysis.mainNumbers(draws, window: hw),
             CooccurrenceAnalysis.analyze(draws, lastN: w),
             StructureAnalysis.analyze(w.map { Array(draws.suffix($0)) } ?? draws),
             RandomnessTests.run(draws))
        }.value
        (frequency, euroFrequency, hotCold, cooccurrence, structure, randomness) = result
        computedFor = key
        isComputing = false
    }
}

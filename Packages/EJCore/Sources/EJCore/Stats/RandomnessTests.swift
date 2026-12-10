import Foundation

public struct HypothesisTestResult: Codable, Hashable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let family: String
    public let statistic: Double
    public let pValue: Double
    public var holmP: Double = 1
    public var bhQ: Double = 1
    public let detail: String

    public var significantAfterCorrection: Bool { holmP < 0.05 }
    public var nominallySignificant: Bool { pValue < 0.05 }
}

public struct Anomaly: Codable, Hashable, Identifiable, Sendable {
    public var id: String { testName }
    public let testName: String
    public let pValue: Double
    public let adjustedP: Double
    public let note: String
}

public struct RandomnessReport: Codable, Sendable {
    public let drawCount: Int
    public let tests: [HypothesisTestResult]
    public let anomalies: [Anomaly]
    public let nominalRejections: Int
    public let expectedFalsePositives: Double
    public let conclusion: String
}

public enum RandomnessTests {
    /// Test serii Walda–Wolfowitza dla ciągu binarnego. Zwraca (z, p).
    public static func runsTest(_ x: [Bool]) -> (z: Double, p: Double) {
        let n1 = Double(x.filter { $0 }.count), n0 = Double(x.count) - n1
        guard n1 > 0, n0 > 0 else { return (0, 1) }
        var runs = 1.0
        for i in 1..<x.count where x[i] != x[i - 1] { runs += 1 }
        let n = n0 + n1
        let mu = 2 * n0 * n1 / n + 1
        let varR = 2 * n0 * n1 * (2 * n0 * n1 - n) / (n * n * (n - 1))
        guard varR > 0 else { return (0, 1) }
        let z = (runs - mu) / varR.squareRoot()
        return (z, SpecialFunctions.twoSidedNormalP(z))
    }

    /// Test Ljunga–Boxa dla autokorelacji do opóźnienia h.
    public static func ljungBox(_ x: [Double], maxLag h: Int) -> (q: Double, p: Double, acf: [Double]) {
        let n = Double(x.count)
        guard x.count > h + 2 else { return (0, 1, []) }
        var q = 0.0
        var acf: [Double] = []
        for k in 1...h {
            let r = Descriptive.autocorrelation(x, lag: k)
            acf.append(r)
            q += r * r / (n - Double(k))
        }
        q *= n * (n + 2)
        return (q, SpecialFunctions.chiSquareSF(q, df: Double(h)), acf)
    }

    public static func run(_ draws: [Draw]) -> RandomnessReport {
        let sorted = draws.sorted { $0.day < $1.day }
        var tests: [HypothesisTestResult] = []
        // 1. Chi² jednorodności liczb głównych (cała historia i okna)
        for w in [nil, 500, 100] as [Int?] {
            let f = FrequencyAnalysis.main(sorted, lastN: w)
            guard f.drawCount >= 20 else { continue }
            tests.append(HypothesisTestResult(name: "χ² liczby główne – \(f.windowLabel)", family: "chi-kwadrat",
                                              statistic: f.chiSquare, pValue: f.pValue,
                                              detail: "df=\(f.degreesOfFreedom), n=\(f.drawCount)"))
        }
        // 2. Chi² liczb dodatkowych osobno w każdym okresie zasad
        for rules in RuleBook.all {
            let f = FrequencyAnalysis.euro(sorted, ruleSet: rules)
            guard f.drawCount >= 20 else { continue }
            tests.append(HypothesisTestResult(name: "χ² liczby dodatkowe \(rules.displayName)", family: "chi-kwadrat",
                                              statistic: f.chiSquare, pValue: f.pValue,
                                              detail: "df=\(f.degreesOfFreedom), n=\(f.drawCount)"))
        }
        // 3. Test serii dla każdej liczby głównej (obecność w kolejnych losowaniach)
        if sorted.count >= 30 {
            for k in 1...50 {
                let seq = sorted.map { $0.main.contains(k) }
                let r = runsTest(seq)
                tests.append(HypothesisTestResult(name: "test serii – liczba \(k)", family: "test serii",
                                                  statistic: r.z, pValue: r.p, detail: "z=\(String(format: "%.2f", r.z))"))
            }
        }
        // 4. Autokorelacja sum oraz wskaźników obecności (Ljung–Box)
        if sorted.count >= 50 {
            let sums = sorted.map { Double($0.main.reduce(0, +)) }
            let lb = ljungBox(sums, maxLag: 10)
            tests.append(HypothesisTestResult(name: "Ljung–Box suma liczb (lag 1–10)", family: "autokorelacja",
                                              statistic: lb.q, pValue: lb.p,
                                              detail: "ACF(1)=\(String(format: "%.3f", lb.acf.first ?? 0))"))
            for k in 1...50 {
                let ind = sorted.map { $0.main.contains(k) ? 1.0 : 0.0 }
                let r = ljungBox(ind, maxLag: 5)
                tests.append(HypothesisTestResult(name: "Ljung–Box liczba \(k) (lag 1–5)", family: "autokorelacja",
                                                  statistic: r.q, pValue: r.p, detail: ""))
            }
        }
        // 5. Struktura losowań vs rozkłady teoretyczne
        if sorted.count >= 30 {
            for c in StructureAnalysis.analyze(sorted).all {
                tests.append(HypothesisTestResult(name: "zgodność: \(c.name)", family: "struktura",
                                                  statistic: c.chiSquare, pValue: c.pValue, detail: "df=\(c.degreesOfFreedom)"))
            }
        }
        // Korekta wielokrotnego testowania dla całej rodziny testów
        let ps = tests.map(\.pValue)
        let holm = MultipleTesting.adjust(ps, method: .holm)
        let bh = MultipleTesting.adjust(ps, method: .benjaminiHochberg)
        for i in tests.indices { tests[i].holmP = holm[i]; tests[i].bhQ = bh[i] }
        let anomalies = tests.filter { $0.bhQ < 0.05 }.map {
            Anomaly(testName: $0.name, pValue: $0.pValue, adjustedP: $0.bhQ,
                    note: "Odchylenie istotne po korekcie FDR. Nie jest to dowód przewidywalności – wymaga potwierdzenia na nowych danych (walidacja prospektywna).")
        }
        let nominal = tests.filter(\.nominallySignificant).count
        let expectedFP = 0.05 * Double(tests.count)
        let conclusion: String
        if anomalies.isEmpty {
            conclusion = "Brak odchyleń istotnych po korekcie wielokrotnego testowania. \(nominal) z \(tests.count) testów " +
                "dało p<0,05 bez korekty, przy ok. \(String(format: "%.1f", expectedFP)) oczekiwanych fałszywych alarmach – wynik zgodny z losowością."
        } else {
            conclusion = "Wykryto \(anomalies.count) anomalii po korekcie FDR. Anomalia statystyczna w przeszłości nie oznacza możliwości przewidywania – " +
                "sprawdź, czy utrzymuje się w kolejnych losowaniach (Research Agent monitoruje to automatycznie)."
        }
        return RandomnessReport(drawCount: sorted.count, tests: tests, anomalies: anomalies, nominalRejections: nominal,
                                expectedFalsePositives: expectedFP, conclusion: conclusion)
    }
}

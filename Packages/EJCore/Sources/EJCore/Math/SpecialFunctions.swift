import Foundation

/// Kombinatoryka i rozkłady dyskretne.
public enum Combinatorics {
    /// Symbol Newtona C(n, k) jako Double (dokładny dla wartości używanych w aplikacji).
    public static func choose(_ n: Int, _ k: Int) -> Double {
        guard k >= 0, n >= 0, k <= n else { return 0 }
        let k = min(k, n - k)
        var r = 1.0
        if k == 0 { return 1 }
        for i in 1...k {
            r = r * Double(n - k + i) / Double(i)
        }
        return r.rounded()
    }

    /// P(X = k) w rozkładzie hipergeometrycznym: populacja N, K sukcesów, n losowań.
    public static func hypergeometric(k: Int, N: Int, K: Int, n: Int) -> Double {
        guard k >= 0, k <= n, k <= K, n - k <= N - K else { return 0 }
        return choose(K, k) * choose(N - K, n - k) / choose(N, n)
    }

    public static func binomialPMF(k: Int, n: Int, p: Double) -> Double {
        guard k >= 0, k <= n else { return 0 }
        return exp(lnChoose(n, k) + Double(k) * log(p) + Double(n - k) * log1p(-p))
    }

    public static func lnChoose(_ n: Int, _ k: Int) -> Double {
        SpecialFunctions.lnGamma(Double(n + 1)) - SpecialFunctions.lnGamma(Double(k + 1)) - SpecialFunctions.lnGamma(Double(n - k + 1))
    }
}

/// Funkcje specjalne potrzebne do wartości p (port klasycznych algorytmów; zweryfikowane względem SciPy
/// w module Pythona – patrz analytics/tests/test_special_functions.py).
public enum SpecialFunctions {
    /// ln Γ(x) – aproksymacja Lanczosa (g = 7, n = 9), dokładność ~1e-15.
    public static func lnGamma(_ x: Double) -> Double {
        let g = 7.0
        let coef: [Double] = [0.99999999999980993, 676.5203681218851, -1259.1392167224028,
                              771.32342877765313, -176.61502916214059, 12.507343278686905,
                              -0.13857109526572012, 9.9843695780195716e-6, 1.5056327351493116e-7]
        if x < 0.5 {
            return log(Double.pi / abs(sin(Double.pi * x))) - lnGamma(1 - x)
        }
        let xx = x - 1
        var a = coef[0]
        let t = xx + g + 0.5
        for i in 1..<9 { a += coef[i] / (xx + Double(i)) }
        return 0.5 * log(2 * Double.pi) + (xx + 0.5) * log(t) - t + log(a)
    }

    /// Regularyzowana dolna funkcja gamma P(a, x).
    public static func regularizedGammaP(_ a: Double, _ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x < a + 1 { return gammaSeries(a, x) }
        return 1 - gammaContinuedFraction(a, x)
    }

    /// Regularyzowana górna funkcja gamma Q(a, x) = 1 − P(a, x).
    public static func regularizedGammaQ(_ a: Double, _ x: Double) -> Double {
        if x <= 0 { return 1 }
        if x < a + 1 { return 1 - gammaSeries(a, x) }
        return gammaContinuedFraction(a, x)
    }

    private static func gammaSeries(_ a: Double, _ x: Double) -> Double {
        var sum = 1.0 / a
        var del = sum
        var ap = a
        for _ in 0..<10_000 {
            ap += 1
            del *= x / ap
            sum += del
            if abs(del) < abs(sum) * 1e-15 { break }
        }
        return sum * exp(-x + a * log(x) - lnGamma(a))
    }

    private static func gammaContinuedFraction(_ a: Double, _ x: Double) -> Double {
        let fpmin = 1e-300
        var b = x + 1 - a
        var c = 1 / fpmin
        var d = 1 / b
        var h = d
        var i = 1.0
        while i < 10_000 {
            let an = -i * (i - a)
            b += 2
            d = an * d + b
            if abs(d) < fpmin { d = fpmin }
            c = b + an / c
            if abs(c) < fpmin { c = fpmin }
            d = 1 / d
            let del = d * c
            h *= del
            if abs(del - 1) < 1e-15 { break }
            i += 1
        }
        return exp(-x + a * log(x) - lnGamma(a)) * h
    }

    /// Funkcja przeżycia rozkładu chi-kwadrat: P(X ≥ x) przy df stopniach swobody.
    public static func chiSquareSF(_ x: Double, df: Double) -> Double {
        regularizedGammaQ(df / 2, x / 2)
    }

    /// Dystrybuanta standardowego rozkładu normalnego.
    public static func normalCDF(_ z: Double) -> Double {
        0.5 * erfc(-z / 2.0.squareRoot())
    }

    /// Dwustronna wartość p dla statystyki z.
    public static func twoSidedNormalP(_ z: Double) -> Double {
        min(1, 2 * (1 - normalCDF(abs(z))))
    }

    /// Kwantyl standardowego rozkładu normalnego (algorytm Acklama, błąd < 1.2e-9).
    public static func normalQuantile(_ p: Double) -> Double {
        precondition(p > 0 && p < 1)
        let a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02,
                 1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00]
        let b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02,
                 6.680131188771972e+01, -1.328068155288572e+01]
        let c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00,
                 -2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00]
        let d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00]
        let pLow = 0.02425
        if p < pLow {
            let q = (-2 * log(p)).squareRoot()
            return (((((c[0]*q+c[1])*q+c[2])*q+c[3])*q+c[4])*q+c[5]) / ((((d[0]*q+d[1])*q+d[2])*q+d[3])*q+1)
        } else if p <= 1 - pLow {
            let q = p - 0.5
            let r = q * q
            return (((((a[0]*r+a[1])*r+a[2])*r+a[3])*r+a[4])*r+a[5])*q / (((((b[0]*r+b[1])*r+b[2])*r+b[3])*r+b[4])*r+1)
        } else {
            let q = (-2 * log(1 - p)).squareRoot()
            return -(((((c[0]*q+c[1])*q+c[2])*q+c[3])*q+c[4])*q+c[5]) / ((((d[0]*q+d[1])*q+d[2])*q+d[3])*q+1)
        }
    }

    /// Regularyzowana niekompletna funkcja beta I_x(a, b) (ułamek łańcuchowy Lentza).
    public static func regularizedIncompleteBeta(_ x: Double, a: Double, b: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let lbeta = lnGamma(a + b) - lnGamma(a) - lnGamma(b)
        let front = exp(log(x) * a + log(1 - x) * b + lbeta)
        if x < (a + 1) / (a + b + 2) {
            return front * betaCF(x, a: a, b: b) / a
        }
        return 1 - front * betaCF(1 - x, a: b, b: a) / b
    }

    private static func betaCF(_ x: Double, a: Double, b: Double) -> Double {
        let fpmin = 1e-300
        let qab = a + b, qap = a + 1, qam = a - 1
        var c = 1.0
        var d = 1 - qab * x / qap
        if abs(d) < fpmin { d = fpmin }
        d = 1 / d
        var h = d
        for m in 1...10_000 {
            let m = Double(m)
            let m2 = 2 * m
            var aa = m * (b - m) * x / ((qam + m2) * (a + m2))
            d = 1 + aa * d; if abs(d) < fpmin { d = fpmin }
            c = 1 + aa / c; if abs(c) < fpmin { c = fpmin }
            d = 1 / d; h *= d * c
            aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
            d = 1 + aa * d; if abs(d) < fpmin { d = fpmin }
            c = 1 + aa / c; if abs(c) < fpmin { c = fpmin }
            d = 1 / d
            let del = d * c
            h *= del
            if abs(del - 1) < 1e-15 { break }
        }
        return h
    }

    /// Dwustronna wartość p dla statystyki t-Studenta o df stopniach swobody.
    public static func studentTTwoSidedP(_ t: Double, df: Double) -> Double {
        guard df > 0, t.isFinite else { return t.isNaN ? 1 : 0 }
        let x = df / (df + t * t)
        return min(1, regularizedIncompleteBeta(x, a: df / 2, b: 0.5))
    }
}

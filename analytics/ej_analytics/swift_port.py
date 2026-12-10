"""Wierne porty algorytmów numerycznych z EJCore (Swift) – testowane względem SciPy.

Dzięki temu poprawność wzorów użytych w aplikacji iOS jest sprawdzona w środowisku bez Xcode.
Każda funkcja odpowiada 1:1 funkcji w Packages/EJCore/Sources/EJCore/Math/SpecialFunctions.swift
lub Models/PredictiveModel.swift.
"""
from __future__ import annotations

import math

LANCZOS = [0.99999999999980993, 676.5203681218851, -1259.1392167224028, 771.32342877765313,
           -176.61502916214059, 12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6,
           1.5056327351493116e-7]


def ln_gamma(x: float) -> float:
    if x < 0.5:
        return math.log(math.pi / abs(math.sin(math.pi * x))) - ln_gamma(1 - x)
    xx = x - 1
    a = LANCZOS[0]
    t = xx + 7.5
    for i in range(1, 9):
        a += LANCZOS[i] / (xx + i)
    return 0.5 * math.log(2 * math.pi) + (xx + 0.5) * math.log(t) - t + math.log(a)


def _gamma_series(a, x):
    s = d = 1.0 / a
    ap = a
    for _ in range(10000):
        ap += 1
        d *= x / ap
        s += d
        if abs(d) < abs(s) * 1e-15:
            break
    return s * math.exp(-x + a * math.log(x) - ln_gamma(a))


def _gamma_cf(a, x):
    fpmin = 1e-300
    b = x + 1 - a
    c = 1 / fpmin
    d = 1 / b
    h = d
    i = 1.0
    while i < 10000:
        an = -i * (i - a)
        b += 2
        d = an * d + b
        d = fpmin if abs(d) < fpmin else d
        c = b + an / c
        c = fpmin if abs(c) < fpmin else c
        d = 1 / d
        dl = d * c
        h *= dl
        if abs(dl - 1) < 1e-15:
            break
        i += 1
    return math.exp(-x + a * math.log(x) - ln_gamma(a)) * h


def gamma_q(a, x):
    if x <= 0:
        return 1.0
    return 1 - _gamma_series(a, x) if x < a + 1 else _gamma_cf(a, x)


def chi2_sf(x, df):
    return gamma_q(df / 2, x / 2)


def normal_cdf(z):
    return 0.5 * math.erfc(-z / math.sqrt(2))


def normal_quantile(p):
    a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02,
         -3.066479806614716e+01, 2.506628277459239e+00]
    b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01,
         -1.328068155288572e+01]
    c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00,
         4.374664141464968e+00, 2.938163982698783e+00]
    d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00]
    pl = 0.02425
    if p < pl:
        q = math.sqrt(-2 * math.log(p))
        return (((((c[0]*q+c[1])*q+c[2])*q+c[3])*q+c[4])*q+c[5]) / ((((d[0]*q+d[1])*q+d[2])*q+d[3])*q+1)
    if p <= 1 - pl:
        q = p - 0.5
        r = q * q
        return (((((a[0]*r+a[1])*r+a[2])*r+a[3])*r+a[4])*r+a[5])*q / (((((b[0]*r+b[1])*r+b[2])*r+b[3])*r+b[4])*r+1)
    q = math.sqrt(-2 * math.log(1 - p))
    return -(((((c[0]*q+c[1])*q+c[2])*q+c[3])*q+c[4])*q+c[5]) / ((((d[0]*q+d[1])*q+d[2])*q+d[3])*q+1)


def _beta_cf(x, a, b):
    fpmin = 1e-300
    qab, qap, qam = a + b, a + 1, a - 1
    c = 1.0
    d = 1 - qab * x / qap
    d = fpmin if abs(d) < fpmin else d
    d = 1 / d
    h = d
    for m in range(1, 10001):
        m2 = 2 * m
        aa = m * (b - m) * x / ((qam + m2) * (a + m2))
        d = 1 + aa * d; d = fpmin if abs(d) < fpmin else d
        c = 1 + aa / c; c = fpmin if abs(c) < fpmin else c
        d = 1 / d; h *= d * c
        aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
        d = 1 + aa * d; d = fpmin if abs(d) < fpmin else d
        c = 1 + aa / c; c = fpmin if abs(c) < fpmin else c
        d = 1 / d
        dl = d * c
        h *= dl
        if abs(dl - 1) < 1e-15:
            break
    return h


def inc_beta(x, a, b):
    if x <= 0:
        return 0.0
    if x >= 1:
        return 1.0
    lbeta = ln_gamma(a + b) - ln_gamma(a) - ln_gamma(b)
    front = math.exp(math.log(x) * a + math.log(1 - x) * b + lbeta)
    if x < (a + 1) / (a + b + 2):
        return front * _beta_cf(x, a, b) / a
    return 1 - front * _beta_cf(1 - x, b, a) / b


def t_two_sided_p(t, df):
    return min(1.0, inc_beta(df / (df + t * t), df / 2, 0.5))


def holm(p):
    m = len(p)
    order = sorted(range(m), key=lambda i: p[i])
    adj = [0.0] * m
    running = 0.0
    for rank, i in enumerate(order):
        running = max(running, min(1.0, (m - rank) * p[i]))
        adj[i] = running
    return adj


def bh(p):
    m = len(p)
    order = sorted(range(m), key=lambda i: p[i])
    adj = [0.0] * m
    running = 1.0
    for rank in range(m - 1, -1, -1):
        i = order[rank]
        running = min(running, min(1.0, p[i] * m / (rank + 1)))
        adj[i] = running
    return adj


def inclusion_normalize(weights, k):
    """Port Inclusion.normalize: wagi → prawdopodobieństwa włączenia (suma k, każde ≤ 1)."""
    n = len(weights)
    w = [max(x, 1e-12) for x in weights]
    p = [0.0] * n
    capped = set()
    for _ in range(n):
        free = [i for i in range(n) if i not in capped]
        remaining = k - len(capped)
        total = sum(w[i] for i in free)
        newly = False
        for i in free:
            p[i] = remaining * w[i] / total if total > 0 else remaining / len(free)
            if p[i] >= 1:
                p[i] = 1.0
                capped.add(i)
                newly = True
        if not newly:
            break
    for i in capped:
        p[i] = 1.0
    return p


def frequency_chi2_corrected(counts, n_draws, pool=50, picks=5):
    """Port FrequencyAnalysis.analyze: chi² z korektą (K−1)/(K−k) dla losowania bez zwracania."""
    e = n_draws * picks / pool
    chi = sum((c - e) ** 2 / e for c in counts)
    adj = chi * (pool - 1) / (pool - picks)
    return adj, chi2_sf(adj, pool - 1)


def bayes_eb_posterior(counts, n, pool, picks, min_strength=50.0):
    """Port BayesianModel.posterior (Beta-Binomial, empiryczny Bayes metodą momentów)."""
    p0 = picks / pool
    if n == 0:
        return [p0] * pool, math.inf
    rates = [c / n for c in counts]
    mean = sum(rates) / pool
    obs_var = sum((r - mean) ** 2 for r in rates) / (pool - 1)
    excess = obs_var - p0 * (1 - p0) / n
    if excess <= 0:
        return [p0] * pool, math.inf
    s = max(min_strength, p0 * (1 - p0) / excess - 1)
    a, b = s * p0, s * (1 - p0)
    return inclusion_normalize([(c + a) / (n + a + b) for c in counts], picks), s

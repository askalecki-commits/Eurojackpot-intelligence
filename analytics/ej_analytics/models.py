"""Modele i walk-forward backtesting (te same zasady co w aplikacji), plus modele cięższe (sklearn)."""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from scipy import stats

from .data import Draw
from .swift_port import bayes_eb_posterior, holm, inclusion_normalize

P0 = 0.1  # 5/50


def counts(sets, pool=50):
    c = np.zeros(pool)
    for s in sets:
        for x in s:
            c[x - 1] += 1
    return c


# ---------------- Modele statystyczne (lustrzane względem EJCore) ----------------

def uniform(history):
    return np.full(50, P0)


def frequency(history, alpha=20.0, window=0):
    sets = [d.main for d in (history[-window:] if window else history)]
    c = counts(sets)
    rates = (c + alpha * P0) / (len(sets) + alpha)
    return np.array(inclusion_normalize(list(rates), 5))


def ewma(history, half_life=30.0, alpha=10.0):
    decay = 0.5 ** (1 / half_life)
    sets = [d.main for d in history][-int(half_life * 12):]
    c, tw = np.zeros(50), 0.0
    for age, s in enumerate(reversed(sets)):
        w = decay ** age
        tw += w
        for x in s:
            c[x - 1] += w
    return np.array(inclusion_normalize(list((c + alpha * P0) / (tw + alpha)), 5))


def bayesian(history, min_strength=50.0):
    c = counts([d.main for d in history])
    return np.array(bayes_eb_posterior(list(c), len(history), 50, 5, min_strength)[0])


def markov(history, alpha=50.0):
    if len(history) < 2:
        return np.full(50, P0)
    cnt = np.zeros((50, 50))
    rows = np.zeros(50)
    for a, b in zip(history[:-1], history[1:]):
        for j in a.main:
            rows[j - 1] += 1
            for i in b.main:
                cnt[j - 1, i - 1] += 1
    T = (cnt + alpha * P0) / (rows[:, None] + alpha)
    score = T[[j - 1 for j in history[-1].main]].sum(axis=0)
    return np.array(inclusion_normalize(list(score), 5))


# ---------------- Cechy dla modeli ML (identyczne z FeatureBuilder w Swift) ----------------

FEATURES = ["rate10", "rate25", "rate50", "rate100", "rateAll", "gap", "inLast", "inLast2", "position", "even"]


class FeatureBuilder:
    def __init__(self, sets, pool=50, picks=5):
        self.sets, self.pool, self.p0 = sets, pool, picks / pool
        n = len(sets)
        self.prefix = np.zeros((n + 1, pool + 1), dtype=np.int32)
        self.last = np.full((n + 1, pool + 1), -1, dtype=np.int32)
        for t, s in enumerate(sets):
            self.prefix[t + 1] = self.prefix[t]
            self.last[t + 1] = self.last[t]
            for x in s:
                self.prefix[t + 1, x] += 1
                self.last[t + 1, x] = t

    def _rate(self, x, t, w):
        s = max(0, t - w)
        return 1.0 if t - s == 0 else (self.prefix[t, x] - self.prefix[s, x]) / (t - s) / self.p0

    def features(self, x, t):
        last = self.last[t, x]
        gap = t if last < 0 else t - 1 - last
        return [self._rate(x, t, 10), self._rate(x, t, 25), self._rate(x, t, 50), self._rate(x, t, 100),
                self._rate(x, t, t), min(5, gap * self.p0), float(t >= 1 and x in self.sets[t - 1]),
                float(t >= 2 and x in self.sets[t - 2]), x / self.pool, float(x % 2 == 0)]

    def training(self, lo, hi):
        X, y = [], []
        for t in range(max(1, lo), min(hi, len(self.sets))):
            for x in range(1, self.pool + 1):
                X.append(self.features(x, t))
                y.append(float(x in self.sets[t]))
        return np.array(X), np.array(y)

    def query(self, t):
        return np.array([self.features(x, t) for x in range(1, self.pool + 1)])


def sklearn_model(estimator_factory, train_draws=250):
    """Fabryka modelu: trenuj estimator na ostatnich `train_draws` losowaniach i prognozuj kolejne."""
    def predict(history):
        sets = [d.main for d in history]
        if len(sets) < 30:
            return np.full(50, P0)
        fb = FeatureBuilder(sets)
        X, y = fb.training(max(10, len(sets) - train_draws), len(sets))
        est = estimator_factory()
        est.fit(X, y)
        p = est.predict_proba(fb.query(len(sets)))[:, 1] if hasattr(est, "predict_proba") else est.predict(fb.query(len(sets)))
        return np.array(inclusion_normalize(list(np.clip(p, 1e-6, None)), 5))
    return predict


# ---------------- Walk-forward backtest ----------------

@dataclass
class BacktestResult:
    name: str
    tested: int
    mean_hits: float
    brier: float
    brier_uniform: float
    brier_skill: float
    p_one_sided: float
    hit_distribution: list
    holm_p: float = 1.0


def sample_ticket(p, rng):
    """Ważone losowanie 5 liczb bez zwracania proporcjonalnie do p (jak Sampling.weightedSubset)."""
    w = np.array(p, dtype=float)
    chosen = []
    for _ in range(5):
        q = w / w.sum()
        i = rng.choice(50, p=q)
        chosen.append(i + 1)
        w[i] = 0
    return chosen


def backtest(name, model, draws: list[Draw], test_draws=200, tickets=10, refit_every=1, seed=1, min_history=100):
    rng = np.random.default_rng(seed)
    n = len(draws)
    lo = max(min_history, n - test_draws)
    hits, b_model, b_uni, dist = [], [], [], [0] * 6
    p = None
    for step, t in enumerate(range(lo, n)):
        if p is None or step % refit_every == 0:
            p = model(draws[:t])  # wyłącznie dane sprzed losowania t
        y = np.zeros(50)
        y[[x - 1 for x in draws[t].main]] = 1
        b_model.append(np.mean((p - y) ** 2))
        b_uni.append(np.mean((P0 - y) ** 2))
        hs = []
        for _ in range(tickets):
            h = len(set(sample_ticket(p, rng)) & set(draws[t].main))
            dist[h] += 1
            hs.append(h)
        hits.append(np.mean(hs))
    d = np.array(b_model) - np.array(b_uni)
    if np.std(d) < 1e-15:
        pval = 1.0
    else:
        tt = stats.ttest_1samp(d, 0.0, alternative="less")
        pval = float(tt.pvalue)
    bm, bu = float(np.mean(b_model)), float(np.mean(b_uni))
    return BacktestResult(name, len(hits), float(np.mean(hits)), bm, bu, 1 - bm / bu, pval, dist)


def compare(models: dict, draws, **kw):
    res = [backtest(k, m, draws, **kw) for k, m in models.items()]
    cand = [r for r in res if r.name != "uniform"]
    for r, h in zip(cand, holm([r.p_one_sided for r in cand])):
        r.holm_p = h
    winners = [r for r in cand if r.holm_p < 0.05 and r.mean_hits >= 0.5]
    verdict = ("Żaden model nie wykazał istotnej przewagi nad losowym – domyślnie generator losowy."
               if not winners else f"Istotna przewaga: {max(winners, key=lambda r: r.brier_skill).name} (wymaga potwierdzenia prospektywnego)")
    return res, verdict


# ---------------- Monte Carlo (wektorowo) ----------------

def monte_carlo(n_sims=100_000, seed=7, strategy_p=None):
    """Rozkład trafień głównych dla strategii vs teoria przy uczciwym losowaniu."""
    rng = np.random.default_rng(seed)
    draws = np.argsort(rng.random((n_sims, 50)), axis=1)[:, :5]
    if strategy_p is None:
        tickets = np.argsort(rng.random((n_sims, 50)), axis=1)[:, :5]
    else:
        # Gumbel-top-k = losowanie bez zwracania proporcjonalne do wag
        g = np.log(np.asarray(strategy_p))[None, :] - np.log(-np.log(rng.random((n_sims, 50))))
        tickets = np.argsort(-g, axis=1)[:, :5]
    dm = np.zeros((n_sims, 50), dtype=bool)
    np.put_along_axis(dm, draws, True, axis=1)
    hits = np.take_along_axis(dm, tickets, axis=1).sum(axis=1)
    observed = np.bincount(hits, minlength=6)
    theo = np.array([stats.hypergeom.pmf(k, 50, 5, 5) for k in range(6)])
    return observed, theo

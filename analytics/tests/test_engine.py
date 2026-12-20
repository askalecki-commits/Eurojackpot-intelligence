"""Testy modułu analitycznego oraz WERYFIKACJA algorytmów silnika Swift (porty 1:1) względem SciPy."""
import datetime as dt
import json
import math
import os
import sys

import numpy as np
import pytest
from scipy import special, stats

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from ej_analytics import swift_port as sp  # noqa: E402
from ej_analytics.data import (Draw, from_csv, merge, parse_lotto_json, rules_for, synthetic_draws,  # noqa: E402
                               to_csv, validate)
from ej_analytics.models import (FeatureBuilder, backtest, bayesian, compare, ewma, frequency,  # noqa: E402
                                 markov, monte_carlo, uniform)


# ---------- funkcje specjalne (porty z SpecialFunctions.swift) ----------

@pytest.mark.parametrize("x", [0.1, 0.5, 1, 2.5, 10, 50.5, 170])
def test_ln_gamma(x):
    assert sp.ln_gamma(x) == pytest.approx(special.gammaln(x), rel=1e-12, abs=1e-12)


@pytest.mark.parametrize("x,df", [(49, 49), (70, 49), (0.5, 1), (3.84, 1), (20, 11), (200, 150), (1e-3, 5)])
def test_chi2_sf(x, df):
    assert sp.chi2_sf(x, df) == pytest.approx(stats.chi2.sf(x, df), rel=1e-9, abs=1e-14)


@pytest.mark.parametrize("p", [1e-6, 0.01, 0.025, 0.2, 0.5, 0.8, 0.975, 0.999])
def test_normal_quantile(p):
    assert sp.normal_quantile(p) == pytest.approx(stats.norm.ppf(p), rel=1.5e-9, abs=2e-9)


@pytest.mark.parametrize("t,df", [(2.0, 10), (0.3, 3), (-1.5, 25), (4.0, 199), (0.0, 7)])
def test_t_two_sided(t, df):
    assert sp.t_two_sided_p(t, df) == pytest.approx(2 * stats.t.sf(abs(t), df), rel=1e-9, abs=1e-14)


def test_reference_values_used_in_swift_tests():
    # wartości zakodowane w EJCoreTests/MathTests
    assert stats.chi2.sf(49, 49) == pytest.approx(0.473128, abs=1e-5)
    assert stats.chi2.sf(70, 49) == pytest.approx(0.026055, abs=1e-5)
    assert 2 * stats.t.sf(2.0, 10) == pytest.approx(0.073388, abs=1e-5)


def test_multiple_testing_matches_statsmodels_definition():
    p = [0.01, 0.04, 0.03, 0.005]
    assert sp.holm(p) == pytest.approx([0.03, 0.06, 0.06, 0.02])
    assert sp.bh(p) == pytest.approx([0.02, 0.04, 0.04, 0.02])


def test_inclusion_normalize():
    p = sp.inclusion_normalize([100] + [1] * 49, 5)
    assert sum(p) == pytest.approx(5)
    assert p[0] == 1.0 and max(p) <= 1.0


# ---------- kombinatoryka i klasy wygranych ----------

def test_jackpot_odds_per_era():
    assert math.comb(50, 5) * math.comb(8, 2) == 59_325_280
    assert math.comb(50, 5) * math.comb(10, 2) == 95_344_200
    assert math.comb(50, 5) * math.comb(12, 2) == 139_838_160


def test_sum_distribution_mean_and_variance():
    # dokładny rozkład sumy (jak StructureAnalysis.sumDistribution), sprawdzony symulacją
    dp = np.zeros((6, 241))
    dp[0, 0] = 1
    for x in range(1, 51):
        for c in range(5, 0, -1):
            dp[c, x:] += dp[c - 1, :241 - x]
    dist = dp[5] / math.comb(50, 5)
    assert dist.sum() == pytest.approx(1)
    mean = (np.arange(241) * dist).sum()
    assert mean == pytest.approx(127.5)
    rng = np.random.default_rng(0)
    sims = np.argsort(rng.random((200_000, 50)), axis=1)[:, :5].sum(axis=1) + 5
    assert sims.mean() == pytest.approx(127.5, abs=0.2)
    assert sims.var() == pytest.approx(((np.arange(241) - mean) ** 2 * dist).sum(), rel=0.02)


def test_corrected_chi2_is_calibrated_for_sampling_without_replacement():
    """Korekta (K−1)/(K−k) w FrequencyAnalysis daje jednostajny rozkład p-wartości przy H0."""
    rng = np.random.default_rng(1)
    pvals = []
    for _ in range(600):
        draws = np.argsort(rng.random((300, 50)), axis=1)[:, :5]
        c = np.bincount(draws.ravel(), minlength=50)
        pvals.append(sp.frequency_chi2_corrected(list(c), 300)[1])
    pvals = np.array(pvals)
    assert 0.03 < (pvals < 0.05).mean() < 0.075
    assert stats.kstest(pvals, "uniform").pvalue > 0.01


def test_bayes_collapses_to_uniform_without_heterogeneity():
    draws = synthetic_draws(800, seed=3)
    p = bayesian(draws)
    assert np.allclose(p, 0.1, atol=0.03)


def test_bayes_detects_real_bias():
    rng = np.random.default_rng(4)
    w = np.ones(50)
    w[:5] = 3.0  # silnie obciążona „maszyna”
    sets = [list(rng.choice(np.arange(1, 51), 5, replace=False, p=w / w.sum())) for _ in range(800)]
    c = np.zeros(50)
    for s in sets:
        for x in s:
            c[x - 1] += 1
    post, strength = sp.bayes_eb_posterior(list(c), 800, 50, 5)
    assert math.isfinite(strength)
    assert np.mean(post[:5]) > 0.15


# ---------- dane ----------

def test_rule_eras():
    assert rules_for(dt.date(2014, 10, 9)).euro_max == 8
    assert rules_for(dt.date(2014, 10, 10)).euro_max == 10
    assert rules_for(dt.date(2022, 3, 25)).euro_max == 12


def test_validation_and_merge():
    good = Draw(dt.date(2026, 12, 8), [1, 4, 17, 24, 47], [7, 8], source="t")
    bad = Draw(dt.date(2013, 1, 4), [1, 2, 3, 4, 5], [9, 10], source="t")
    assert validate(good, dt.date(2026, 12, 10)) == []
    assert validate(bad, dt.date(2026, 12, 10))
    conflict = Draw(dt.date(2026, 12, 8), [2, 4, 17, 24, 47], [7, 8], source="x")
    merged, ins, conf, rej = merge([good], [conflict, bad], dt.date(2026, 12, 10))
    assert len(merged) == 1 and len(conf) == 1 and len(rej) == 1 and merged[0].main == [1, 4, 17, 24, 47]


def test_csv_roundtrip():
    d = synthetic_draws(40)
    back = from_csv(to_csv(d))
    assert [x.main for x in back] == [x.main for x in d]
    assert [x.euro for x in back] == [x.euro for x in d]


def test_lotto_parser_same_fixture_as_swift():
    payload = json.loads("""{"totalRows":1,"items":[{"drawSystemId":728,"drawDate":"2026-12-08T20:15:00Z","gameType":"EuroJackpot",
      "results":[{"drawDate":"2026-12-08T20:15:00Z","drawSystemId":728,"gameType":"EuroJackpot",
      "resultsJson":[47,1,24,4,17],"specialResults":[8,7]}]}]}""")
    d = parse_lotto_json(payload)
    assert len(d) == 1 and d[0].main == [1, 4, 17, 24, 47] and d[0].euro == [7, 8] and d[0].draw_number == 728


# ---------- modele / backtest ----------

def test_feature_builder_no_leakage():
    sets = [d.main for d in synthetic_draws(300, seed=9)]
    fb1 = FeatureBuilder(sets)
    sets2 = list(sets)
    sets2[150] = [1, 2, 3, 4, 5]
    fb2 = FeatureBuilder(sets2)
    for x in range(1, 51):
        assert fb1.features(x, 150) == fb2.features(x, 150)


@pytest.mark.parametrize("model", [uniform, frequency, ewma, bayesian, markov])
def test_model_distributions_valid(model):
    p = model(synthetic_draws(300, seed=5))
    assert len(p) == 50 and p.sum() == pytest.approx(5) and p.max() <= 1 + 1e-9 and p.min() >= 0


def test_backtest_uniform_matches_theory():
    r = backtest("uniform", uniform, synthetic_draws(400, seed=6), test_draws=200, tickets=10)
    assert r.tested == 200
    assert r.mean_hits == pytest.approx(0.5, abs=0.08)
    assert r.brier_skill == pytest.approx(0.0, abs=1e-12)
    assert r.p_one_sided == 1.0


def test_no_model_beats_random_on_fair_data():
    res, verdict = compare({"uniform": uniform, "frequency": frequency, "ewma": ewma, "bayesian": bayesian, "markov": markov},
                           synthetic_draws(450, seed=7), test_draws=150, tickets=5, refit_every=5)
    assert "Żaden model" in verdict


def test_monte_carlo_matches_hypergeometric():
    obs, theo = monte_carlo(100_000, seed=1)
    chi = stats.chisquare(obs[:4], theo[:4] / theo[:4].sum() * obs[:4].sum())
    assert chi.pvalue > 0.001
    p = np.ones(50)
    p[:10] = 5
    obs2, _ = monte_carlo(100_000, seed=2, strategy_p=p / p.sum() * 5)
    # strategia nielosowa przy uczciwym losowaniu ma tę samą średnią trafień
    assert (np.arange(6) * obs2).sum() / obs2.sum() == pytest.approx(0.5, abs=0.01)


def _mock_lotto(draws, calls):
    """Atrapa API zgodna ze specyfikacją LOTTO OpenAPI v1.0 (Pagination / DrawResultsGrouped / ListItemModel)."""
    import io
    import json
    import urllib.parse
    srt = sorted(draws, key=lambda d: d.day, reverse=True)

    def group(d):
        date = d.day.isoformat() + "T20:00:00Z"
        return {"drawSystemId": d.draw_number, "drawDate": date, "gameType": "EuroJackpot",
                "isNewEuroJackpotDraw": d.day.isoformat() >= "2022-03-25", "showSpecialResults": True,
                "results": [{"drawDate": date, "drawSystemId": d.draw_number, "gameType": "EuroJackpot",
                             "resultsJson": [int(x) for x in d.main], "specialResults": [int(x) for x in d.euro]}]}

    def opener(req, timeout=30):
        calls.append(req.full_url)
        assert req.get_header("Secret") == "KLUCZ" and req.get_header("Authorization") == "secret: KLUCZ"
        u = urllib.parse.urlparse(req.full_url)
        q = dict(urllib.parse.parse_qsl(u.query))
        if u.path.endswith("/last-results-per-game"):
            assert q["gameType"] == "EuroJackpot"
            return io.BytesIO(json.dumps([group(srt[0])]).encode())
        assert u.path == "/api/open/v1/lotteries/draw-results/by-gametype"
        assert q["game"] == "EuroJackpot" and q["sort"] == "drawDate" and q["order"] == "DESC"
        i, n = int(q["index"]), int(q["size"])
        body = {"code": 200, "totalRows": len(srt), "showMorePossible": i * n < len(srt),
                "items": [group(d) for d in srt[(i - 1) * n:i * n]]}
        return io.BytesIO(json.dumps(body).encode())
    return opener


def test_fetch_lotto_history_paged_and_incremental():
    from ej_analytics.data import fetch_lotto_history
    src = synthetic_draws(250, seed=3)
    for i, d in enumerate(src):
        d.draw_number = i + 1
    calls = []
    got = fetch_lotto_history("KLUCZ", opener=_mock_lotto(src, calls))
    assert [d.day for d in got] == [d.day for d in src] and len(calls) == 3
    calls = []
    one = fetch_lotto_history("KLUCZ", since=src[-2].day, opener=_mock_lotto(src, calls))
    assert [d.day for d in one] == [src[-1].day] and len(calls) == 1
    assert fetch_lotto_history("KLUCZ", since=src[-1].day, opener=_mock_lotto(src, [])) == []
    gap = fetch_lotto_history("KLUCZ", since=src[-5].day, page_size=3, opener=_mock_lotto(src, []))
    assert [d.day for d in gap] == [d.day for d in src[-4:]]


def test_bayern_archive_zip():
    """Oficjalne archiwum LOTTO Bayern (ZIP → TXT): ta sama atrapa co w testach PWA."""
    import io
    from pathlib import Path
    from ej_analytics.data import fetch_bayern_archive
    blob = (Path(__file__).resolve().parents[2] / "pwa/tests/fixtures/bayern_sample.zip").read_bytes()
    draws = fetch_bayern_archive(opener=lambda req, timeout=60: io.BytesIO(blob))
    assert [d.day.isoformat() for d in draws] == ["2012-03-23", "2012-03-30", "2026-12-15", "2026-12-18"]
    assert draws[0].main == [6, 11, 23, 31, 46] and draws[0].euro == [1, 5]

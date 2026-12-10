"""Wartości referencyjne (golden) dla testów zgodności implementacji: Python ↔ JavaScript (PWA) ↔ Swift (iOS).

    python analytics/scripts/make_golden.py pwa/tests/fixtures/synthetic_draws.json pwa/tests/fixtures/golden.json

Ten sam plik golden.json czytają: pwa/tests/core/golden.test.mjs oraz EJCoreTests/GoldenTests.swift.
Funkcje specjalne liczone są dodatkowo przez SciPy (niezależna implementacja).
"""
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

import datetime as dt  # noqa: E402

from scipy import stats  # noqa: E402

from ej_analytics.data import Draw  # noqa: E402
from ej_analytics.models import bayesian, counts, ewma, frequency, markov  # noqa: E402
from ej_analytics.swift_port import bh, frequency_chi2_corrected, holm  # noqa: E402


def main(src, dst):
    raw = json.load(open(src, encoding="utf-8"))
    draws = [Draw(day=dt.date.fromisoformat(d["date"]), main=d["main"], euro=d["euro"]) for d in raw]
    c = counts([d.main for d in draws])
    chi, p = frequency_chi2_corrected(list(c), len(draws))
    pvals = [0.01, 0.04, 0.03, 0.2, 0.5, 0.001]
    golden = {
        "draws": len(draws),
        "special": {
            "chi2_sf": [[x, k, float(stats.chi2.sf(x, k))] for x, k in [(49, 49), (70, 49), (10, 3), (3.5, 1)]],
            "t_two_sided": [[t, df, float(2 * stats.t.sf(abs(t), df))] for t, df in [(2, 10), (-1.3, 25), (0.4, 199)]],
            "normal_quantile": [[q, float(stats.norm.ppf(q))] for q in [0.975, 0.5, 0.01, 0.999]],
            "holm_input": pvals, "holm": holm(pvals), "bh": bh(pvals),
        },
        "frequency_main": {"counts": [int(x) for x in c], "chi2_corrected": chi, "p": p},
        "models_main": {
            "frequency_alpha20": list(map(float, frequency(draws, alpha=20.0))),
            "ewma_hl30_alpha10": list(map(float, ewma(draws, half_life=30.0, alpha=10.0))),
            "bayesian_min50": list(map(float, bayesian(draws, min_strength=50.0))),
            "markov_alpha50": list(map(float, markov(draws, alpha=50.0))),
        },
    }
    json.dump(golden, open(dst, "w", encoding="utf-8"), indent=1)
    print(f"golden: {len(draws)} losowań, chi2={chi:.4f}, p={p:.4f}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])

"""Eksperyment zasadności cięższych modeli (XGBoost-podobny Gradient Boosting, MLP, LSTM).

    python scripts/run_experiments.py [draws.csv]

Bez pliku CSV używa danych SYNTETYCZNYCH (uczciwy generator) – wynik pokazuje wtedy, jak wygląda
„brak przewagi” i kalibruje odsetek fałszywych alarmów metody. Z prawdziwymi danymi (eksport z aplikacji
lub `python -m ej_analytics.fetch`) daje rzeczywistą ocenę.

LSTM: nie jest trenowany domyślnie. Przy ~1000 losowaniach i 10 cechach na liczbę sieć rekurencyjna ma
o rzędy wielkości więcej parametrów niż dostępnych niezależnych obserwacji; dodatkowo GBM i MLP (mniejsze
modele tej samej klasy) nie wykazują przewagi – w takim przypadku LSTM nie jest uzasadniony.
"""
from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from sklearn.ensemble import HistGradientBoostingClassifier, RandomForestClassifier  # noqa: E402
from sklearn.neural_network import MLPClassifier  # noqa: E402

from ej_analytics.data import from_csv, synthetic_draws  # noqa: E402
from ej_analytics.models import bayesian, compare, ewma, frequency, markov, sklearn_model, uniform  # noqa: E402


def main():
    if len(sys.argv) > 1:
        draws = from_csv(open(sys.argv[1], encoding="utf-8").read())
        label = f"dane rzeczywiste ({len(draws)} losowań)"
    else:
        draws = synthetic_draws(700, seed=2024)
        label = "dane SYNTETYCZNE (uczciwy generator)"
    models = {
        "uniform": uniform,
        "frequency": frequency,
        "ewma": ewma,
        "bayesian": bayesian,
        "markov": markov,
        "random_forest": sklearn_model(lambda: RandomForestClassifier(n_estimators=30, max_depth=5, min_samples_leaf=60, random_state=0)),
        "gradient_boosting": sklearn_model(lambda: HistGradientBoostingClassifier(max_depth=3, max_iter=60, learning_rate=0.05)),
        "mlp": sklearn_model(lambda: MLPClassifier(hidden_layer_sizes=(16,), max_iter=60, random_state=0)),
    }
    res, verdict = compare(models, draws, test_draws=150, tickets=5, refit_every=10)
    print(f"Walk-forward, {label}, 150 losowań testowych, 5 zestawów/losowanie\n")
    print(f"{'model':<18}{'trafienia':>10}{'Brier':>10}{'skill %':>10}{'p':>8}{'p Holm':>8}")
    for r in sorted(res, key=lambda r: -r.brier_skill):
        print(f"{r.name:<18}{r.mean_hits:>10.3f}{r.brier:>10.5f}{r.brier_skill * 100:>10.3f}{r.p_one_sided:>8.3f}{r.holm_p:>8.3f}")
    print("\n" + verdict)


if __name__ == "__main__":
    main()

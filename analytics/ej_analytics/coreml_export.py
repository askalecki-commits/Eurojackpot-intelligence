"""Eksport modelu scikit-learn (Random Forest na cechach FeatureBuilder) do Core ML.

Użycie (po zgromadzeniu danych – np. CSV wyeksportowany z aplikacji):
    python -m ej_analytics.coreml_export draws.csv out/NumberRF.mlmodel

Uwaga: aplikacja domyślnie trenuje Random Forest na urządzeniu (czysty Swift), bo model musi być
ponownie trenowany po każdym losowaniu i oceniany walk-forward. Eksport do Core ML służy do porównań
i ewentualnego dostarczenia modelu „zamrożonego” – wdrażaj go tylko, jeżeli backtest wykaże przewagę.
"""
from __future__ import annotations

import sys

from sklearn.ensemble import RandomForestClassifier

from .data import from_csv
from .models import FEATURES, FeatureBuilder


def train(draws, train_draws=400):
    sets = [d.main for d in draws]
    fb = FeatureBuilder(sets)
    X, y = fb.training(max(10, len(sets) - train_draws), len(sets))
    rf = RandomForestClassifier(n_estimators=30, max_depth=5, min_samples_leaf=60, random_state=42)
    rf.fit(X, y.astype(int))  # Core ML wymaga etykiet całkowitych
    return rf


def export(rf, path):
    import coremltools as ct  # opcjonalna zależność
    model = ct.converters.sklearn.convert(rf, FEATURES, "appears")
    model.short_description = "EuroJackpot Intelligence – P(liczba w kolejnym losowaniu) – model eksperymentalny"
    model.save(path)
    return path


if __name__ == "__main__":
    draws = from_csv(open(sys.argv[1], encoding="utf-8").read())
    print(export(train(draws), sys.argv[2]))

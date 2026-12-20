"""Pobranie pełnej historii i zapis do CSV (do importu w aplikacji).

    python -m ej_analytics.fetch eurojackpot.csv                 # bez klucza: archiwum LOTTO Bayern
    LOTTO_API_KEY=... python -m ej_analytics.fetch plik.csv      # dodatkowo oficjalne API LOTTO
"""
import os
import sys

from .data import fetch_bayern_archive, fetch_lotto_history, merge, to_csv


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "eurojackpot.csv"
    draws = fetch_bayern_archive()
    print(f"Archiwum LOTTO Bayern: {len(draws)} losowań")
    if os.environ.get("LOTTO_API_KEY"):
        api = fetch_lotto_history()
        print(f"API LOTTO: {len(api)} losowań")
        draws = draws + api
    merged, inserted, conflicts, rejected = merge([], draws)
    with open(out, "w", encoding="utf-8") as f:
        f.write(to_csv(merged))
    print(f"Zapisano {len(merged)} losowań do {out}; odrzucono {len(rejected)}, konflikty {len(conflicts)}")


if __name__ == "__main__":
    main()

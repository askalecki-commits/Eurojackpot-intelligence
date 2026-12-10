"""Pobranie pełnej historii z oficjalnego API i zapis do CSV (do importu w aplikacji).

    LOTTO_API_KEY=... python -m ej_analytics.fetch eurojackpot.csv
"""
import sys

from .data import fetch_lotto_history, merge, to_csv


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "eurojackpot.csv"
    draws = fetch_lotto_history()
    merged, inserted, conflicts, rejected = merge([], draws)
    with open(out, "w", encoding="utf-8") as f:
        f.write(to_csv(merged))
    print(f"Zapisano {len(merged)} losowań do {out}; odrzucono {len(rejected)}, konflikty {len(conflicts)}")


if __name__ == "__main__":
    main()

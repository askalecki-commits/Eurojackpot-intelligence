#!/usr/bin/env python3
"""Generuje App/Resources/{pl,en}.lproj/Localizable.strings i weryfikuje:
- każdy klucz L("…") użyty w kodzie Swift istnieje (również klucze dynamiczne),
- specyfikatory formatu są identyczne w PL i EN.
Kod wyjścia ≠ 0 przy błędach (używane jako test w CI)."""
import os, re, sys
sys.path.insert(0, os.path.dirname(__file__))
from strings_data import S

ROOT = os.path.join(os.path.dirname(__file__), "..")
APP = os.path.join(ROOT, "App")
DYNAMIC = {
    "algo": ["uniform", "frequency", "wma", "ewma", "bayesian", "cooccurrence", "randomForest", "onlineLogistic", "neuralNet", "ensemble"],
    "analysis": ["frequency", "hotCold", "cooccurrence", "structure", "randomness"],
    "hypothesis": ["confirmed", "rejected", "inconclusive"],
    "log": ["data", "evaluation", "training", "experiment", "promotion", "rejection", "rollback", "info", "warning"],
    "status": ["active", "champion", "challenger", "retired"],
    "tab": ["dashboard", "analysis", "generator", "backtest", "models", "learning", "history", "mySets", "budget", "settings"],
}
spec = re.compile(r"%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?(?:ld|lld|d|f|@|e|g|%)")

used = set()
for dp, _, fs in os.walk(APP):
    for f in fs:
        if f.endswith(".swift"):
            used |= set(re.findall(r'L\("([A-Za-z0-9_.]+)"', open(os.path.join(dp, f), encoding="utf-8").read()))
for prefix, vals in DYNAMIC.items():
    used |= {f"{prefix}.{v}" for v in vals}

errors = []
for k in sorted(used):
    if k not in S:
        errors.append(f"brak tłumaczenia: {k}")
for k, (pl, en) in S.items():
    if spec.findall(pl) != spec.findall(en):
        errors.append(f"różne specyfikatory w {k}: {spec.findall(pl)} vs {spec.findall(en)}")
unused = sorted(set(S) - used)

def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")

for lang, idx in (("pl", 0), ("en", 1)):
    d = os.path.join(APP, "Resources", f"{lang}.lproj")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "Localizable.strings"), "w", encoding="utf-8") as fh:
        fh.write(f"/* Wygenerowano przez tools/gen_strings.py – nie edytuj ręcznie. Język: {lang} */\n")
        for k in sorted(S):
            fh.write(f'"{k}" = "{esc(S[k][idx])}";\n')

print(f"kluczy w kodzie: {len(used)}, w słowniku: {len(S)}, nieużywane: {len(unused)}")
if unused:
    print("nieużywane:", ", ".join(unused))
if errors:
    print("\n".join(errors))
    sys.exit(1)
print("OK")

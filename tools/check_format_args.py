#!/usr/bin/env python3
"""Sprawdza, czy liczba argumentów w wywołaniach L("klucz", …) zgadza się z liczbą specyfikatorów formatu."""
import os, re, sys
sys.path.insert(0, os.path.dirname(__file__))
from strings_data import S
spec = re.compile(r"%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?(ld|lld|d|f|@|e|g)")
APP = os.path.join(os.path.dirname(__file__), "..", "App")
errors = 0
for dp, _, fs in os.walk(APP):
    for f in fs:
        if not f.endswith(".swift"):
            continue
        src = open(os.path.join(dp, f), encoding="utf-8").read()
        for m in re.finditer(r'\bL\("([A-Za-z0-9_.]+)"', src):
            key = m.group(1)
            i = m.end()
            depth, args, cur = 1, [], ""
            while depth > 0 and i < len(src):
                c = src[i]
                if c in "([{": depth += 1
                elif c in ")]}": depth -= 1
                if depth == 0: break
                if c == "," and depth == 1:
                    args.append(cur); cur = ""
                else:
                    cur += c
                i += 1
            args.append(cur)
            n_args = len([a for a in args[1:]]) if args and args[0].strip() == "" else 0
            n_spec = len(spec.findall(S.get(key, ("", ""))[0]))
            if n_args != n_spec:
                errors += 1
                print(f"{f}: {key}: argumentów {n_args}, specyfikatorów {n_spec}")
print("OK" if not errors else f"{errors} błędów")
sys.exit(1 if errors else 0)

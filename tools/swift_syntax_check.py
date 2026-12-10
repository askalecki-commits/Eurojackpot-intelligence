#!/usr/bin/env python3
"""Sprawdzenie składni plików Swift parserem tree-sitter (bez kompilatora – NIE wykrywa błędów typów)."""
import os, sys
import tree_sitter_swift as tss
from tree_sitter import Language, Parser

parser = Parser(Language(tss.language()))
root = os.path.join(os.path.dirname(__file__), "..")
bad = 0
total = 0

def errors(node, out):
    if node.type == "ERROR" or node.is_missing:
        out.append(node)
    for c in node.children:
        errors(c, out)

for d in ["App", "AppTests", "AppUITests", "Packages"]:
    for dp, _, fs in os.walk(os.path.join(root, d)):
        for f in sorted(fs):
            if not f.endswith(".swift"):
                continue
            total += 1
            p = os.path.join(dp, f)
            src = open(p, "rb").read()
            tree = parser.parse(src)
            errs = []
            errors(tree.root_node, errs)
            if errs:
                bad += 1
                for e in errs[:5]:
                    line = e.start_point[0] + 1
                    snippet = src.splitlines()[e.start_point[0]].decode("utf-8", "replace").strip()
                    print(f"{os.path.relpath(p, root)}:{line}: {'MISSING ' + e.type if e.is_missing else 'ERROR'}: {snippet[:120]}")
print(f"{total} plików, {bad} z błędami składni")
sys.exit(1 if bad else 0)

#!/usr/bin/env bash
# Przygotowanie projektu na macOS: generuje EuroJackpotIntelligence.xcodeproj i uruchamia testy rdzenia.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || { echo "Instaluję XcodeGen (Homebrew)…"; brew install xcodegen; }
python3 tools/gen_strings.py
xcodegen generate
(cd Packages/EJCore && swift test)
open EuroJackpotIntelligence.xcodeproj

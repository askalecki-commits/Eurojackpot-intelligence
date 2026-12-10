# EuroJackpot Intelligence

Natywna aplikacja iOS (Swift, SwiftUI, MVVM, SwiftData, Swift Charts) do naukowej analizy wyników EuroJackpot.
Aplikacja pobiera wyniki, testuje hipotezy statystyczne, porównuje modele (statystyczne i ML) z generatorem
losowym metodą walk-forward, prowadzi niemodyfikowalny rejestr prognoz i kontroluje wydatki.

> **Stanowisko naukowe.** Losowania EuroJackpot są niezależne. Aplikacja nie zakłada przewagi żadnego modelu:
> każdy model jest porównywany z generatorem losowym na danych spoza zbioru treningowego, z korektą wielokrotnego
> testowania. Jeżeli żaden model nie ma istotnej przewagi, metodą domyślną jest generator losowy.
> Prawdopodobieństwo głównej wygranej dla dowolnego zestawu wynosi 1 : 139 838 160.

## Zawartość repozytorium

| Ścieżka | Opis |
|---|---|
| `Packages/EJCore` | Silnik (czysty Swift, bez UI): dane, statystyka, modele, generator, backtest, Monte Carlo, Self-Learning Engine, finanse + testy XCTest |
| `App/` | Aplikacja SwiftUI: 10 zakładek, SwiftData, Keychain, Face ID, BackgroundTasks, PL/EN |
| `AppTests/`, `AppUITests/` | Testy jednostkowe i interfejsu aplikacji |
| `analytics/` | Moduł Python (NumPy, Pandas, SciPy, scikit-learn): weryfikacja algorytmów, eksperymenty ML, eksport do Core ML |
| `project.yml` | Specyfikacja projektu Xcode (XcodeGen) |
| `tools/` | Generator lokalizacji, ikony i kontrole jakości |
| `.github/workflows/ios.yml` | CI na zdalnym macOS (build + testy) |

## Szybki start (macOS + Xcode 15/16)

```bash
./scripts/bootstrap.sh        # instaluje XcodeGen, generuje projekt, uruchamia testy EJCore, otwiera Xcode
```

W Xcode: wybierz zespół w *Signing & Capabilities*, wybierz iPhone lub symulator, ⌘R.
Szczegóły: [docs/INSTALLATION.md](docs/INSTALLATION.md).

## Dane

Oficjalne źródło: API Totalizatora Sportowego `https://developers.lotto.pl` (bezpłatny klucz wydawany przez LOTTO,
wpisywany w Ustawieniach i przechowywany w pęku kluczy). Awaryjnie: import CSV/JSON
(format: `date,draw_number,m1..m5,e1,e2,jackpot,currency,source`). Pełna historia może zostać pobrana skryptem
`LOTTO_API_KEY=… python -m ej_analytics.fetch eurojackpot.csv` i zaimportowana w zakładce *Historia losowań*.

## Status

Zobacz [PROJECT_STATUS.md](PROJECT_STATUS.md) – w tym jasne oznaczenie elementów, których nie można było
skompilować w środowisku bez Xcode. Dokumentacja techniczna: [TECHNICAL_DOCUMENTATION.md](TECHNICAL_DOCUMENTATION.md).
Historia zmian: [CHANGELOG.md](CHANGELOG.md).

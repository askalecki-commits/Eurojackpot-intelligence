# EuroJackpot Intelligence

Aplikacja do naukowej analizy wyników EuroJackpot w dwóch wersjach o identycznym silniku:
**PWA** (działa od razu na iPhonie przez Safari, offline) oraz **natywna aplikacja iOS** (Swift, SwiftUI, MVVM,
SwiftData, Swift Charts) budowana i testowana w GitHub Actions na macOS.

**Na iPhonie bez Maca:** https://askalecki-commits.github.io/Eurojackpot-intelligence/ → Safari → Udostępnij →
Do ekranu początkowego. Pełna instrukcja: [docs/INSTALL_IPHONE.md](docs/INSTALL_IPHONE.md).
Źródło danych działa bez klucza (archiwum LOTTO Bayern); opcjonalny klucz API LOTTO: [docs/LOTTO_API_KEY.md](docs/LOTTO_API_KEY.md).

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
| `pwa/` | Progressive Web App: ten sam silnik w JavaScript (`pwa/js/core`), interfejs, service worker (offline), testy jednostkowe i funkcjonalne (Playwright, emulacja iPhone'a) |
| `pwa/data/` | Wyniki i stan samouczenia aktualizowane automatycznie przez GitHub Actions po każdym losowaniu |
| `project.yml` | Specyfikacja projektu Xcode (XcodeGen) |
| `tools/` | Generator lokalizacji, ikony i kontrole jakości |
| `.github/workflows/ios.yml` | CI na zdalnym macOS: `swift test`, testy aplikacji na symulatorze, kompilacja arm64 (.ipa bez podpisu), Python i zgodność Python↔JS |
| `.github/workflows/pwa.yml` | Testy PWA + publikacja na GitHub Pages |
| `.github/workflows/update-data.yml` | Wt/pt po losowaniu: pobranie wyników z API LOTTO, cykl samouczenia, prognozy na kolejne losowanie, publikacja |
| `.github/workflows/testflight.yml` | Podpisany build → TestFlight (wymaga konta Apple Developer) |

## Szybki start (macOS + Xcode 15/16)

```bash
./scripts/bootstrap.sh        # instaluje XcodeGen, generuje projekt, uruchamia testy EJCore, otwiera Xcode
```

W Xcode: wybierz zespół w *Signing & Capabilities*, wybierz iPhone lub symulator, ⌘R.
Szczegóły: [docs/INSTALLATION.md](docs/INSTALLATION.md).

## Dane

Główne źródło, **bez klucza**: oficjalne archiwum wyników LOTTO Bayern (organizator Eurojackpot w Niemczech),
`archiv_eurojackpot.zip` – pełna historia od 23.03.2012. GitHub Actions pobiera je po każdym losowaniu, waliduje
regułami gry i publikuje jako `pwa/data/draws.json`; z tego pliku korzystają PWA i aplikacja iOS.
Opcjonalnie: API Totalizatora Sportowego `https://developers.lotto.pl` (bezpłatny klucz wydawany przez LOTTO, patrz
[docs/LOTTO_API_KEY.md](docs/LOTTO_API_KEY.md)). Awaryjnie: import CSV/JSON
(format: `date,draw_number,m1..m5,e1,e2,jackpot,currency,source`). Skrypt: `python -m ej_analytics.fetch eurojackpot.csv`.

## Status

Zobacz [PROJECT_STATUS.md](PROJECT_STATUS.md) – w tym jasne oznaczenie elementów, których nie można było
skompilować w środowisku bez Xcode. Dokumentacja techniczna: [TECHNICAL_DOCUMENTATION.md](TECHNICAL_DOCUMENTATION.md).
Historia zmian: [CHANGELOG.md](CHANGELOG.md).

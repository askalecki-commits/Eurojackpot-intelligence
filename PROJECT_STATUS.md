# PROJECT_STATUS – EuroJackpot Intelligence

Stan na: 2026-12-10 · wersja 1.0.0 (build 1)

## Środowisko, w którym powstał kod – WAŻNE

Kod powstał w środowisku Linux **bez Xcode i bez kompilatora Swift** (pobranie toolchaina Swift było zablokowane
przez politykę sieci). W związku z tym:

| Element | Kompilacja | Testy | Uwagi |
|---|---|---|---|
| `Packages/EJCore` (silnik Swift) | ❌ niekompilowany | ❌ XCTest nieuruchomione | Składnia sprawdzona parserem tree-sitter (56/56 plików bez błędów). Algorytmy numeryczne zweryfikowane przez porty 1:1 w Pythonie względem SciPy. |
| `App/` (SwiftUI) | ❌ niekompilowana | ❌ | Składnia OK (tree-sitter). Wszystkie 342 klucze lokalizacji PL/EN i liczba argumentów formatów sprawdzone automatycznie. |
| `AppTests`, `AppUITests` | ❌ | ❌ | Do uruchomienia w Xcode / CI macOS. |
| `analytics/` (Python) | ✅ | ✅ **48/48 testów** | `python -m pytest analytics/tests` |
| Eksport Core ML | ✅ | ✅ | Wygenerowano `.mlmodel` (coremltools 9 + scikit-learn 1.5.2). |
| Lokalizacja, ikona, ekran startowy | ✅ wygenerowane | ✅ `tools/gen_strings.py`, `tools/check_format_args.py` | |

**Pierwszy krok na Macu:** `./scripts/bootstrap.sh` (lub workflow CI `.github/workflows/ios.yml`). Ponieważ kod
nie był kompilowany, należy spodziewać się drobnych poprawek kompilacji (np. inferencji typów w SwiftUI);
logika i struktura są kompletne.

## Etapy

| # | Etap | Status | Testy |
|---|---|---|---|
| 1 | Architektura i struktura projektu | ✅ | struktura MVVM, pakiet EJCore, XcodeGen |
| 2 | Baza danych i import wyników | ✅ | walidacja, deduplikacja, konflikty, luki, CSV/JSON, parser API (Swift: XCTest napisane; Python: zaliczone) |
| 3 | Silnik statystyczny | ✅ | chi² z korektą dla losowania bez zwracania (kalibracja potwierdzona symulacją), test serii, Ljung–Box, Holm/BH |
| 4 | Generator zestawów | ✅ | 5 trybów, 1–10 zestawów, blokady/wykluczenia, deduplikacja, uzasadnienie, prawdopodobieństwo |
| 5 | Backtesting | ✅ | walk-forward, test braku wycieku danych, null losowy, Brier, Holm (Python: na danych syntetycznych żaden model nie bije losowego – zgodnie z oczekiwaniem) |
| 6 | Modele ML | ✅ | RF (CART w Swift), SGD online, MLP; Python: RF, Gradient Boosting (odpowiednik XGBoost), MLP |
| 7 | Monte Carlo | ✅ | 10k/100k/1M, maski bitowe, TaskGroup; Python: zgodność z rozkładem hipergeometrycznym |
| 8 | Interfejs iOS | ✅ (niekompilowany) | 10 zakładek, Swift Charts, mapa cieplna, PL/EN, jasny/ciemny |
| 9 | Moduł finansowy | ✅ | rejestr zakładów/wygranych, okresy, ROI, limit |
| 10 | Testy i instalacja | ✅ dokumentacja; ⏳ kompilacja na macOS | INSTALLATION.md, CI |
| 16 | Self-Learning Engine | ✅ | cykl 10 kroków, champion–challenger, GA + AutoML, rollback, Research Agent, pamięć długoterminowa, łańcuch SHA-256 |

## Źródła danych – wynik weryfikacji (2026-12-10)

- **developers.lotto.pl** – oficjalne API Totalizatora Sportowego, bezpłatne, wymaga klucza w nagłówku `secret`
  (klucz po kontakcie z LOTTO). Prefiks ścieżek `/api/open/v1/lotteries/draw-results` potwierdzony; dokładna
  ścieżka historii (`by-date-per-game`) i nazwy pól pochodzą z otwartego kodu klienta publicznego API lotto.pl –
  **do potwierdzenia w Swaggerze po otrzymaniu klucza**. Szablon ścieżki jest edytowalny w Ustawieniach.
- **www.lotto.pl/api/** – robots.txt zabrania automatycznego pobierania → nieużywane.
- **eurojackpot.com** – brak publicznego API ani pliku danych → nieużywane; dostępny import CSV/JSON.
- Żadne dane historyczne nie zostały dołączone do aplikacji (nie wymyślono wyników). Dane syntetyczne służą wyłącznie testom.

## Znane ograniczenia

1. Komunikaty generowane przez silnik (uzasadnienia, werdykty, dziennik AI) są po polsku; interfejs ma PL/EN.
2. BackgroundTasks: iOS sam decyduje o uruchomieniu zadań; brak gwarancji natychmiastowej aktualizacji po losowaniu.
3. Kumulacja – wyświetlana tylko, jeżeli źródło ją podaje.
4. LSTM nie został wdrożony (brak uzasadnienia statystycznego – patrz TECHNICAL_DOCUMENTATION.md §6).
5. Opcjonalny zewnętrzny serwer obliczeniowy nie został zbudowany; ciężkie obliczenia wykonywane są lokalnie podczas ładowania (BGProcessingTask, `requiresExternalPower`).

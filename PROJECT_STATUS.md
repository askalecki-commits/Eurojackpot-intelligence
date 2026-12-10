# PROJECT_STATUS – EuroJackpot Intelligence

Stan na: 2026-12-10 · wersja 1.1.0

## Stan weryfikacji – CI GitHub Actions (macOS 15, Xcode 16.4, Swift 6.1.2)

Zielony przebieg: https://github.com/askalecki-commits/Eurojackpot-intelligence/actions/runs/48644360999

| Element | Kompilacja | Testy | Uwagi |
|---|---|---|---|
| `Packages/EJCore` (silnik Swift) | ✅ | ✅ **36/36** (`swift test`) | w tym `GoldenTests`: zgodność wyników z Pythonem/SciPy |
| `App/` (SwiftUI) – symulator iOS | ✅ | ✅ testy jednostkowe + **4/4 testy UI** | `xcodebuild test` |
| `App/` – fizyczne urządzenie (arm64) | ✅ `ARCHIVE SUCCEEDED` | – | niepodpisany `.ipa` jako artefakt CI |
| `analytics/` (Python) | ✅ | ✅ 48/48 + porównanie golden z JS | |
| PWA (`pwa/`) | ✅ | ✅ 24/24 testy silnika + 24/24 scenariusze e2e (Playwright, iPhone 13) | opublikowana: https://askalecki-commits.github.io/Eurojackpot-intelligence/ |
| Wysyłka do TestFlight (`testflight.yml`) | ⏳ nieprzetestowana | – | wymaga płatnego konta Apple Developer i sekretów ASC |
| Automatyczna aktualizacja danych z API LOTTO | ⏳ czeka na klucz | – | sekret `LOTTO_API_KEY`; dokładna ścieżka historii do potwierdzenia w Swaggerze |

Błędy wykryte dopiero przez kompilator i poprawione: przekroczenie czasu inferencji typów
(`ResearchAgent.topByCount/overdue`, `DrawCodec.exportCSV`), deklaracja wielu zmiennych w jednej linii w klasie
`@Observable` (`GeneratorViewModel`), test UI generatora (przewijanie leniwego `Form`). CI nie maskuje już
błędów `xcodebuild`.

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
| 8 | Interfejs iOS | ✅ (skompilowany w CI) | 10 zakładek, Swift Charts, mapa cieplna, PL/EN, jasny/ciemny |
| 9 | Moduł finansowy | ✅ | rejestr zakładów/wygranych, okresy, ROI, limit |
| 10 | Testy i instalacja | ✅ | CI macOS zielone, docs/INSTALL_IPHONE.md, PWA |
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

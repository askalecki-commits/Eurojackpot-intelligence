# Changelog

## [1.4.0] – 2026-12-20

### Dodano – logowanie w PWA
- Lokalne konto: login + hasło (min. 8 znaków). Przy pierwszym uruchomieniu propozycja utworzenia konta
  (można pominąć i włączyć później w *Ustawienia → Logowanie*).
- Szyfrowanie wszystkich danych w IndexedDB (AES-256-GCM); klucz danych zaszyfrowany kluczem z hasła
  (PBKDF2-SHA-256, 310 000 iteracji, losowa sól, AES-KW). Hasło nie jest nigdzie zapisywane ani wysyłane.
- Wylogowanie, zmiana hasła, wyłączenie logowania (odszyfrowanie danych), „Nie pamiętam hasła” (usunięcie
  zaszyfrowanych danych – wyniki losowań pobierają się ponownie).
- Ochrona przed zgadywaniem (po 5 błędach rosnące opóźnienie) i automatyczne wylogowanie po 5 min w tle.
- Ograniczenie: strona i wyniki losowań są publiczne (GitHub Pages); logowanie chroni dane użytkownika na telefonie.

## [1.3.0] – 2026-12-20

### Dodano – źródło wyników bez klucza
- Wszystkie metody developers.lotto.pl wymagają klucza, a LOTTO nie odpowiedziało na prośbę o klucz. Głównym źródłem
  jest teraz **oficjalne archiwum LOTTO Bayern** (`archiv_eurojackpot.zip`, plik TXT: data + 5 liczb + 2 liczby Euro).
- GitHub Actions pobiera archiwum po każdym losowaniu (parser bez zależności, w tym odczyt ZIP), waliduje rekordy
  regułami gry i publikuje `pwa/data/draws.json`. Pierwszy przebieg: **1017 losowań 23.03.2012 – 18.12.2026,
  0 odrzuconych**; losowanie z 18.12.2026 zgodne z wynikami podanymi w prasie.
- Aplikacja iOS pobiera ten plik z GitHub Pages (`FeedParser`, bez klucza); API LOTTO pozostaje opcjonalne.
- Python: `fetch_bayern_archive`, `parse_bayern_archive`; `python -m ej_analytics.fetch` działa bez klucza.
- Workflow „Aktualizacja wyników i uczenie”: opcja `dry_run` (sprawdzenie źródeł bez zapisu).

## [1.2.0] – 2026-12-17

### Zmieniono – integracja z oficjalnym API LOTTO (specyfikacja „LOTTO OpenAPI v1.0”, tag „Wyniki”)
- Pełna historia pobierana stronami z `draw-results/by-gametype?game=EuroJackpot&index=&size=100&sort=drawDate&order=DESC`
  (ok. 11 zapytań zamiast ~1500 zapytań dzień po dniu w `by-date-per-game`).
- Szybka aktualizacja po losowaniu: `draw-results/last-results-per-game?gameType=EuroJackpot`; przy luce w danych
  dociągane są strony historii.
- Pole sortowania w camelCase (`drawDate`) zgodnie ze specyfikacją (wcześniej `DrawSystemId`).
- Klucz wysyłany w obu wariantach opisanych w specyfikacji: `secret: <klucz>` oraz `Authorization: secret: <klucz>`.
- Kontrola krzyżowa flagi `isNewEuroJackpotDraw` z datą (zasady od 25.03.2022) – niezgodność raportowana w logu.
- API nie podaje kwot kumulacji/wygranych – aplikacja z nich nie korzysta (pola puste, możliwy import CSV).
- Zapisane w ustawieniach stare szablony ścieżek są automatycznie migrowane. Nowa zmienna `LOTTO_LATEST_TEMPLATE`.
- iOS: logika pobierania przeniesiona do `EJCore` (`LottoHistoryFetcher`, transport wstrzykiwany) i objęta testami `swift test`.
- Testy na atrapie API zgodnej ze schematami odpowiedzi ze specyfikacji: JS, Python, Swift.

## [1.1.0] – 2026-12-10

### Dodano
- **PWA** (`pwa/`) – pełna wersja aplikacji uruchamiana na iPhonie przez Safari (ekran początkowy, offline, Face ID przez WebAuthn):
  Pulpit, Analiza (częstości, gorące/zimne, interaktywna mapa ciepła par, struktura, testy losowości), Generator (5 trybów,
  blokady/wykluczenia, strategia własna, porównanie modeli), AI Learning Center, Modele AI, Historia (wyszukiwanie, braki,
  konflikty, ręczne dodawanie, eksport CSV/JSON), Moje zestawy, Backtesting, Monte Carlo (10k/100k/1M), Budżet, Ustawienia (PL/EN,
  motyw, kopia zapasowa). Ciężkie obliczenia w Web Workerze.
- Silnik JavaScript (`pwa/js/core`) – port 1:1 EJCore; zgodność z Pythonem/SciPy i Swiftem sprawdzana wspólnym plikiem
  `pwa/tests/fixtures/golden.json` (generator: `analytics/scripts/make_golden.py`, test Swift: `GoldenTests.swift`).
- Automatyczna aktualizacja wyników i samouczenie po każdym losowaniu (`.github/workflows/update-data.yml`,
  `pwa/scripts/update-data.mjs`) z publikacją PWA na GitHub Pages.
- CI: testy PWA (24 jednostkowe + 24 funkcjonalne w Playwright z emulacją iPhone'a), kompilacja iOS na urządzenie
  (niepodpisany .ipa), workflow TestFlight.
- Dokumentacja: `docs/INSTALL_IPHONE.md`, `docs/LOTTO_API_KEY.md`.

### Naprawiono
- Prognozy w rejestrze: granica czasu losowania ujednolicona (21:00 czasu helsińskiego, wtorek i piątek).

## [1.0.0] – 2026-12-10

### Dodano
- Pakiet **EJCore**: zasady gry w trzech okresach (2/8, 2/10, 2/12), walidacja, scalanie bez duplikatów,
  wykrywanie konfliktów i luk, import/eksport CSV i JSON, parser oficjalnego API lotto.pl, harmonogram losowań.
- Statystyka: częstości z przedziałami Wilsona, okna 10/25/50/100/250/500/całość, gorące/zimne/zaległe,
  współwystępowanie par i trójek (FDR), pary liczb dodatkowych w obrębie okresu, struktura losowań
  (parzyste, niskie, sumy – dokładny rozkład, dziesiątki, liczby kolejne, odstępy, powtórzenia),
  testy losowości (chi², serie, Ljung–Box) z korektami Bonferroniego, Holma i Benjaminiego–Hochberga.
- Modele: Uniform, Frequency, WMA, EWMA, Bayesian (Beta-Binomial EB), Co-occurrence/Markov, Random Forest,
  Online Logistic (SGD), MLP, Ensemble; wersjonowane konfiguracje i opisy ograniczeń.
- Generator: 5 trybów, 1–10 zestawów, blokady i wykluczenia, eliminacja duplikatów, uzasadnienia, oddzielenie
  scoringu od prawdopodobieństwa wygranej.
- Backtesting walk-forward z rozkładem referencyjnym powtarzanego generatora losowego, Brier Score i korektą Holma.
- Monte Carlo 10 000 / 100 000 / 1 000 000 symulacji (równolegle, maski bitowe).
- Self-Learning Engine: cykl uczenia, optymalizacja (algorytm genetyczny, losowe przeszukiwanie/AutoML),
  champion–challenger z wymogiem walidacji prospektywnej, rollback, Research Agent z rejestrem eksperymentów,
  niemodyfikowalny rejestr prognoz (łańcuch SHA-256), pamięć długoterminowa w pliku JSON.
- Aplikacja SwiftUI: Dashboard, Analiza, Generator, Backtesting (+ Monte Carlo), Modele AI, AI Learning Center,
  Historia, Moje zestawy, Budżet, Ustawienia; Face ID, Keychain, BackgroundTasks, kopia zapasowa, PL/EN, tryb jasny/ciemny.
- Moduł Python `analytics/` z testami (48), eksperymentami ML i eksportem do Core ML.
- XcodeGen, CI GitHub Actions (macOS), dokumentacja instalacji.

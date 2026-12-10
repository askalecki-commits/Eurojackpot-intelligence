# Dokumentacja techniczna – EuroJackpot Intelligence

## 1. Architektura

```
App (SwiftUI, MVVM)
 ├─ Views/…            ekrany (10 zakładek) + komponenty (Theme, NumberBall, Card…)
 ├─ ViewModels/        AppModel (stan wspólny, @Observable, @MainActor) + VM ekranów
 ├─ Persistence/       SwiftData (DrawEntity, BetEntity, WinEntity, FavoriteSetEntity) + LearningStore (JSON)
 └─ Services/          LottoAPIClient (URLSession async), Keychain, Face ID, BackgroundTasks, eksport plików
Packages/EJCore        czysta logika domenowa (Foundation), testowalna bez UI
analytics/             moduł Python: porty referencyjne, eksperymenty, Core ML
```

Zasada: cała matematyka i ML znajduje się w EJCore (funkcje czyste: dane → wynik), co umożliwia testy XCTest
bez symulatora i uruchamianie obliczeń poza wątkiem głównym (`Task.detached`, `TaskGroup`).

## 2. Dane

- `RuleBook`: era 1 (2012-03-23…2014-10-09, 5/50 + 2/8, piątki), era 2 (2014-10-10…2022-03-24, 2/10), era 3 (od 2022-03-25, 2/12, wtorki i piątki).
- `DrawValidator`: liczba/zakres/unikalność liczb wg zasad z dnia losowania, data ≥ 2012-03-23 i nie w przyszłości.
- `DrawMerger`: deduplikacja po dniu (dodatkowo `@Attribute(.unique)` w SwiftData), konflikt = ten sam dzień i inne
  liczby → rekord istniejący pozostaje, konflikt pokazany w Historii; uzupełnianie metadanych; wykrywanie luk.
- Źródło: `LottoAPIClient` → `developers.lotto.pl` (HTTPS, TLS ≥ 1.2, sesja efemeryczna, nagłówek `secret` z Keychain).
  Parser `LottoPLParser` jest tolerancyjny na zagnieżdżenie JSON. Szablon ścieżki edytowalny w Ustawieniach.
- Każdy rekord: data, numer losowania, 5+2 liczby, `ruleSetId`, kumulacja (jeśli jest), źródło, `updatedAt`.

## 3. Statystyka

| Analiza | Metoda |
|---|---|
| Częstość | liczności, oczekiwana n·k/K, SD dwumianowe, z-score, 95% CI Wilsona; chi² × (K−1)/(K−k) – korekta dla losowania bez zwracania (kalibracja p-wartości potwierdzona symulacją, test `test_corrected_chi2_is_calibrated…`) |
| Liczby dodatkowe | wyłącznie w obrębie jednego okresu zasad |
| Hot/Cold | z-score w oknie, losowania od ostatniego wystąpienia, najdłuższa i średnia przerwa, zmiana częstości; komunikat o błędzie hazardzisty |
| Współwystępowanie | macierz 50×50, oczekiwana para n·20/2450, p Poissona dwustronne, BH; trójki; powtórzenia kombinacji; pary Euro |
| Struktura | rozkłady hipergeometryczne (parzyste, niskie, powtórzenia), dokładny rozkład sumy (DP), P(brak kolejnych)=C(46,5)/C(50,5), odstępy |
| Losowość | chi², test serii Walda–Wolfowitza (50 liczb), Ljung–Box (sumy, 50 wskaźników), testy zgodności struktury; korekty Holm + BH dla całej rodziny; anomalia = q(BH) < 0,05 |

Funkcje specjalne (ln Γ – Lanczos, niekompletna gamma i beta, kwantyl normalny – Acklam) zweryfikowano względem SciPy (`analytics/tests`).

## 4. Modele

Każdy model zwraca **prawdopodobieństwa włączenia** liczb (suma 5 dla głównych, 2 dla Euro), z których losowane są
zestawy (ważone losowanie bez zwracania). Modele: Uniform, Frequency (okno, α, shrink), WMA, EWMA (półokres),
Bayesian (Beta-Binomial, siła priora z metody momentów – brak heterogeniczności ⇒ rozkład jednostajny),
Co-occurrence/Markov (macierz przejść t−1 → t), Random Forest (CART w Swift, 10 cech, bootstrap, mtry=√p),
Online Logistic (SGD chronologiczny), MLP (1 warstwa ukryta), Ensemble (średnia ważona; wagi z walidacji).
Cechy (`FeatureBuilder`) liczone z prefiksów – dla losowania t używane są tylko losowania 0…t−1 (test braku wycieku).

## 5. Backtesting

- Walk-forward: dla każdego celu t model dopasowywany na `draws[0..<t]` (test `testWalkForwardUsesOnlyPastData`).
- Identyczna liczba zestawów na losowanie dla wszystkich modeli; seed deterministyczny.
- Metryki: liczba losowań, średnia trafień (95% CI), rozkład trafień 0–5, klasy wygranych, Brier Score liczb głównych
  (losowy ≈ 0,09), Brier skill, CI różnicy, różnica vs 0,5 oczekiwanej, rozkład referencyjny R-krotnie powtórzonego
  generatora losowego, empiryczne p, jednostronny sparowany t-test Briera, korekta Holma między modelami.
- Werdykt: przewaga tylko gdy p(Holm) < 0,05 i średnia trafień ≥ oczekiwanej; inaczej rekomendacja = generator losowy.

## 6. Self-Learning Engine (16.x)

`LearningEngine.runCycle` (czysta funkcja stanu) wykonuje: 1) rejestrację nowych danych, 2–3) ocenę zapisanych
prognoz, weryfikację łańcucha, 4) analizę błędów (kalibracja: średnie prawdopodobieństwo trafionych liczb vs 0,1),
5) testy losowości i Research Agent, 6–8) optymalizację rotacyjnie wybranych rodzin (algorytm genetyczny / losowe
przeszukiwanie = AutoML) na zbiorze walidacyjnym z funkcją celu **Brier skill (nie trafienia)**, jednorazowy test
na niezależnym zbiorze końcowym, detekcję przeuczenia (luka walidacja–test), 9) champion–challenger: promocja wyłącznie
po ≥ 20 losowaniach **prospektywnych** i p(Holm) < 0,05; wycofanie challengerów bez przewagi; rollback mistrza
gorszego od losowego, 10) zapis nowych prognoz w łańcuchu SHA-256.

- **Podział chronologiczny**: `[0, validation)` historia, `validation` strojenie, `holdout` (25%) test.
- **Wersjonowanie**: konfiguracja niezmienna; edycja = nowa wersja (challenger) z `parentId`.
- **Rejestr prognoz**: rekord zawiera datę, wersję i odcisk konfiguracji, zestawy i rozkład; hash = SHA-256(treść ‖ hash poprzedni). Weryfikacja wykrywa modyfikację, przerwanie łańcucha i prognozy utworzone po losowaniu. Prognoz na odbyte losowania nie da się zapisać.
- **Research Agent**: katalog hipotez (częstość, Euro, gorące/zimne w 4 oknach, zaległe, powtórzenia, autokorelacja sum, parzystość, pary). Odkrycie na całości + replikacja na drugiej połowie, BH dla partii; status confirmed / inconclusive / rejected; rejestr z odciskiem (bez powtórzeń na tych samych danych) i backoffem po kolejnych odrzuceniach; propozycje nowych challengerów.
- **Pamięć długoterminowa**: `LearningState` (rejestr modeli, prognozy, oceny, eksperymenty, cykle, dziennik decyzji, historia skuteczności, anomalie) w `Application Support/AIMemory/learning-state.json` + kopia poprzedniej wersji; zapis atomowy.
- **XGBoost / sieci / LSTM**: GBM i MLP testowane w `analytics/scripts/run_experiments.py` tym samym protokołem; MLP także na urządzeniu jako challenger. LSTM niewdrożony: ~1000 obserwacji sekwencyjnych to za mało, a mniejsze modele tej klasy nie wykazują przewagi.

## 7. Monte Carlo

Losowania generowane uczciwym generatorem Xoshiro256**; strategie losują zestawy wg swoich rozkładów; trafienia liczone
`popcount(maskaLosowania & maskaZestawu)`. Podział na `activeProcessorCount` zadań (`TaskGroup`), pamięć O(1) na
symulację, sprawdzanie anulowania co 4096 iteracji. Wyniki: rozkład trafień, klasy wygranych z 95% CI Wilsona vs
teoria, średnia trafień z CI, test zgodności z rozkładem hipergeometrycznym.

## 8. Bezpieczeństwo i prywatność

Brak konta i analityki; jedyne połączenie: HTTPS do developers.lotto.pl (ATS bez wyjątków). Klucz API w Keychain
(`AfterFirstUnlockThisDeviceOnly`), nie w kodzie ani w kopii zapasowej. Pliki chronione `completeFileProtectionUntilFirstUserAuthentication`.
Opcjonalna blokada Face ID/Touch ID/kod (LocalAuthentication). Dane finansowe nigdy nie opuszczają urządzenia.
Manifest prywatności `PrivacyInfo.xcprivacy`.

## 9. Zadania w tle

`BGAppRefreshTask` (`…refresh`) – pobranie wyników ok. 2 h po losowaniu; `BGProcessingTask` (`…learning`,
`requiresExternalPower = true`) – cykl uczenia podczas ładowania. Dodatkowo synchronizacja przy uruchomieniu i powrocie
do aplikacji (gdy minęła ponad godzina). Testowanie w Xcode: pauza debuggera i
`e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"com.eurojackpotintelligence.app.refresh"]`.

## 10. Lokalizacja i motyw

`tools/strings_data.py` → `tools/gen_strings.py` generuje `pl.lproj`/`en.lproj` i sprawdza klucze; przełączenie języka
w aplikacji (`L()` + przebudowa widoków). Kolory granat/grafit/złoto z wariantami jasny/ciemny w Assets.

## 11. Testy

- `Packages/EJCore/Tests` – XCTest (matematyka, SHA-256 wektory NIST, dane, statystyka, modele, generator, backtest, ledger, cykl uczenia, Monte Carlo).
- `AppTests` – lokalizacja, ViewModel generatora, kopia zapasowa, HTTPS.
- `AppUITests` – nawigacja, generowanie, język (uruchomienie z `-uiTesting`: baza w pamięci + dane syntetyczne).
- `analytics/tests` – 48 testów (uruchomione: wszystkie zaliczone).

## 12. PWA i automatyzacja (wersja 1.1)

- **Silnik** `pwa/js/core/*.js` to port EJCore (te same wzory, parametry domyślne, przestrzenie przeszukiwania i reguły decyzji).
  Różnice implementacyjne: generator xoshiro128** (32-bit) zamiast xoshiro256** – sekwencje losowe różnią się, rozkłady nie;
  SHA-256 zaimplementowane synchronicznie (wektory NIST w testach); prawdopodobieństwa w rejestrze prognoz zaokrąglane do 1e-6
  przed haszowaniem.
- **Zgodność trzech implementacji:** `analytics/scripts/make_golden.py` liczy wartości referencyjne (SciPy + porty Pythona)
  na wspólnym zbiorze syntetycznym; sprawdzają je `pwa/tests/core/core.test.mjs` (JS) i `GoldenTests.swift` (Swift).
  CI regeneruje plik z Pythona i porównuje z wersją w repozytorium.
- **Dane w PWA:** IndexedDB (`pwa/js/store.js`); przy starcie i na żądanie pobierany jest `data/draws.json` (network-first,
  kopia offline w service workerze). Opcjonalnie bezpośrednio API LOTTO z kluczem użytkownika (może blokować CORS).
  Prawdziwe wyniki automatycznie zastępują dane demonstracyjne.
- **Samouczenie bez włączonego telefonu:** `update-data.yml` (wt/pt 21:30 UTC + ponowienie rano) uruchamia
  `pwa/scripts/update-data.mjs`: pobranie → scalanie/walidacja → `runCycle` (ocena prognoz zapisanych przed losowaniem,
  testy losowości, Research Agent, optymalizacja GA/random search na zbiorze walidacyjnym z niezależnym zbiorem testowym,
  champion–challenger z wymogiem ≥ 20 losowań prospektywnych i p Holma < 0,05, rollback) → zapis prognoz na następne
  losowanie (łańcuch SHA-256) → commit → publikacja PWA. Data commita w git jest niezależnym znacznikiem czasu.
  PWA przyjmuje stan z chmury, jeśli ma więcej cykli i nienaruszony łańcuch; bez stanu w chmurze uczy się lokalnie.
- **Bezpieczeństwo PWA:** CSP `default-src 'self'` (+ `connect-src https://developers.lotto.pl`), brak zewnętrznych skryptów,
  brak analityki; blokada biometryczna przez WebAuthn (weryfikacja lokalna – zabezpieczenie przed podglądem, nie szyfrowanie).
- **Testy:** `cd pwa && npm test` (silnik), `node tests/e2e/run.mjs` (24 scenariusze w przeglądarce: każda zakładka,
  worker, mapa ciepła, walidacje, eksport/kopia, trwałość po przeładowaniu, tryb offline, brak błędów JS).

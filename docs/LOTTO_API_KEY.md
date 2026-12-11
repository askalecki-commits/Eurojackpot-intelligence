# Klucz API LOTTO – uzyskanie i konfiguracja

Aplikacja pobiera wyniki z **oficjalnego API Totalizatora Sportowego (LOTTO)**: `https://developers.lotto.pl`.
Klucz jest **bezpłatny**, ale wydaje go LOTTO – nie można go wygenerować automatycznie.
Bez klucza aplikacja działa w pełni na danych zaimportowanych z pliku CSV/JSON.

## 1. Uzyskanie klucza

1. Wejdź na **https://developers.lotto.pl/** (portal deweloperski LOTTO).
2. Napisz e-mail na adres **openapi@totalizator.pl** (podany na portalu) albo użyj formularza https://www.lotto.pl/kontakt.
   Portal wymaga podania: **imię, nazwisko, nazwa firmy (jeśli dotyczy), e-mail, numer telefonu**.
   W treści napisz krótko: *„Proszę o klucz do LOTTO OpenAPI (wyniki losowań Eurojackpot) do prywatnej, niekomercyjnej aplikacji analitycznej.”*
3. Klucz otrzymasz od LOTTO (zwykle e-mailem). Traktuj go jak hasło – nie publikuj go w kodzie ani w zgłoszeniach.

## Co oferuje API (sprawdzone w specyfikacji OpenAPI „LOTTO OpenAPI v1.0”, 11.12.2026)

- Adres bazowy `https://developers.lotto.pl`, klucz w nagłówku HTTP **`secret`**, odpowiedzi JSON. Usługa bezpłatna;
  portal nie podaje limitów liczby zapytań (aplikacja i tak robi przerwy między zapytaniami i ponawia przy HTTP 429).
- Wyniki: `/api/open/v1/lotteries/draw-results/…` – `last-results`, `last-results-per-game?gameType=…`, `by-date?drawDate=…`
  oraz **`by-date-per-game`** (wymagane: `gameType`, `drawDate`, `index`, `size`, `sort`, `order`).
  `gameType` dla tej gry to dokładnie `EuroJackpot`.
- Inne: liczba wygranych `draw-prizes/eurojackpot/{drawSystemId}`, `draw-statistics/numbers-frequency`, `info/next-draw`,
  `info/game-jackpot` (kumulacja), największe wygrane, punkty LOTTO, zdrapki itp.
- Pola wyniku: `drawSystemId`, `drawDate`, `gameType`, `results[]` z `resultsJson` (5 liczb) i `specialResults` (2 liczby).
- **API nie ma zapytania o zakres dat** – `by-date-per-game` zwraca wyniki jednego dnia. Dlatego aplikacja pyta
  dzień po dniu, wyłącznie o dni losowań (wtorek/piątek). Domyślny szablon:
  `/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot&drawDate={date}&index=1&size=10&sort=drawDate&order=DESC`
- Przykład na stronie portalu ma w ścieżce podwójne `/api/api/…`; niezależne integracje i specyfikacja używają
  pojedynczego `/api/open/v1/…`, więc tak zostawiamy. Gdyby po otrzymaniu klucza pojawił się błąd 404, ustaw zmienną
  `LOTTO_HISTORY_TEMPLATE` (patrz niżej) z wariantem `/api/api/open/v1/…`.
- Publiczne `www.lotto.pl/api/…` (używane przez stronę WWW) jest zablokowane w robots.txt i **nie jest używane**.
- Archiwum Eurojackpot w API prawdopodobnie zaczyna się od startu gry w Polsce (wrzesień 2017). Wcześniejsze losowania
  (od 2012) można dograć importem CSV/JSON.

## 2. Konfiguracja automatycznej aktualizacji (zalecane – działa bez włączonego telefonu)

1. GitHub → repozytorium `Eurojackpot-intelligence` → **Settings → Secrets and variables → Actions**.
2. **New repository secret**: nazwa `LOTTO_API_KEY`, wartość: Twój klucz. Zapisz.
   Sekret jest szyfrowany przez GitHub, niewidoczny w logach i niedostępny dla forków.
3. (Opcjonalnie) zakładka **Variables** → `LOTTO_HISTORY_TEMPLATE` – jeśli ścieżka API różni się od domyślnej.
4. **Actions → „Aktualizacja wyników i uczenie” → Run workflow** – pierwsze uruchomienie pobiera całe archiwum API
   dzień po dniu (ok. 1500 zapytań, 10–20 minut).
   Kolejne uruchamiają się same: wtorek i piątek 21:30 UTC oraz rano następnego dnia (ponowna próba).
5. Sprawdź log kroku *„Pobranie wyników”*: powinien pokazać liczbę pobranych losowań (kilkaset, zależnie od tego, od kiedy API ma archiwum) i wynik cyklu uczenia.

Po każdej aktualizacji workflow zapisuje `pwa/data/draws.json` i `pwa/data/learning-state.json` oraz publikuje PWA –
telefon pobiera nowe wyniki przy następnym otwarciu aplikacji.

## 3. Konfiguracja w aplikacji (opcjonalnie)

- **PWA:** *Więcej → Ustawienia → Źródło danych → Klucz API LOTTO*. Klucz zostaje tylko w pamięci telefonu.
  Uwaga: przeglądarka może zablokować bezpośrednie zapytanie (CORS), jeśli API LOTTO nie zezwala na wywołania ze stron WWW –
  wtedy korzystaj z automatycznej aktualizacji przez GitHub (punkt 2).
- **Aplikacja iOS:** *Ustawienia → Źródło danych* – klucz zapisywany w pęku kluczy (Keychain).
- **Python:** `LOTTO_API_KEY=… python -m ej_analytics.fetch eurojackpot.csv`, a następnie import pliku w aplikacji.

## 4. Rozwiązywanie problemów

| Objaw w logu | Przyczyna / rozwiązanie |
|---|---|
| `Brak LOTTO_API_KEY – pomijam pobieranie` | Sekret nie jest ustawiony lub ma inną nazwę. |
| `API LOTTO: odrzucony klucz (HTTP 401/403)` | Nieprawidłowy lub nieaktywny klucz. |
| `pobrano 0 losowań` i same błędy 404 | Inna ścieżka – ustaw zmienną `LOTTO_HISTORY_TEMPLATE` (np. wariant `/api/api/open/v1/…`). |
| `pobrano 0 losowań` bez błędów | Odpowiedź ma inną strukturę pól – zgłoś przykładową odpowiedź (bez klucza), parser jest w `pwa/js/core/data.js` → `parseLottoJson`. |

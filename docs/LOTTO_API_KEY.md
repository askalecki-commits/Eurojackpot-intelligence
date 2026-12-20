# Klucz API LOTTO – uzyskanie i konfiguracja (OPCJONALNE)

> **Klucz nie jest już potrzebny.** Od wersji 1.3 wyniki pochodzą automatycznie z oficjalnego archiwum
> LOTTO Bayern (`archiv_eurojackpot.zip`, pełna historia od 2012 r., bez klucza) – GitHub Actions pobiera je po
> każdym losowaniu i publikuje dla PWA i aplikacji iOS. Wszystkie metody developers.lotto.pl wymagają klucza
> (sprawdzone 20.12.2026), więc API LOTTO jest tylko dodatkowym źródłem: kontrolą krzyżową i szybszą aktualizacją.

Aplikacja może dodatkowo pobierać wyniki z **oficjalnego API Totalizatora Sportowego (LOTTO)**: `https://developers.lotto.pl`.
Klucz jest **bezpłatny**, ale wydaje go LOTTO – nie można go wygenerować automatycznie.

## 1. Uzyskanie klucza

1. Wejdź na **https://developers.lotto.pl/** (portal deweloperski LOTTO).
2. Napisz e-mail na adres **openapi@totalizator.pl** (podany na portalu) albo użyj formularza https://www.lotto.pl/kontakt.
   Portal wymaga podania: **imię, nazwisko, nazwa firmy (jeśli dotyczy), e-mail, numer telefonu**.
   W treści napisz krótko: *„Proszę o klucz do LOTTO OpenAPI (wyniki losowań Eurojackpot) do prywatnej, niekomercyjnej aplikacji analitycznej.”*
3. Klucz otrzymasz od LOTTO (zwykle e-mailem). Traktuj go jak hasło – nie publikuj go w kodzie ani w zgłoszeniach.

## Co oferuje API (specyfikacja „LOTTO OpenAPI v1.0”, tag „Wyniki”, sprawdzona 17.12.2026)

Adres bazowy `https://developers.lotto.pl`, odpowiedzi JSON, usługa bezpłatna. Portal nie podaje limitów zapytań
(aplikacja ponawia zapytanie przy HTTP 429/5xx z rosnącym opóźnieniem).

| Endpoint (`/api/open/v1/lotteries/draw-results/…`) | Do czego | Użycie w aplikacji |
|---|---|---|
| `by-gametype?game=EuroJackpot&index=&size=&sort=drawDate&order=DESC` | pełna historia gry, stronicowana | **pierwsze pobranie i uzupełnianie luk** (ok. 11 stron po 100) |
| `last-results-per-game?gameType=EuroJackpot` | ostatnie losowanie | **szybka aktualizacja po losowaniu** (1 zapytanie) |
| `by-date-per-game?gameType=…&drawDate=…` | jedna gra, jeden dzień | nieużywany |
| `by-date?drawDate=…`, `last-results` | wszystkie gry | nieużywane |

- Uwaga: w `by-gametype` parametr nazywa się **`game`** (nie `gameType`); `sort` to nazwa właściwości elementu
  w camelCase (`drawDate`, `drawSystemId`).
- **Uwierzytelnienie:** specyfikacja jest niejednoznaczna – schemat bezpieczeństwa podaje nagłówek `secret: <klucz>`,
  a parametry operacji nagłówek `Authorization` z przykładem `secret: {value}`. Aplikacja wysyła **oba**.
- **Pola odpowiedzi:** `Pagination{totalRows, showMorePossible, items[]}` → `DrawResultsGrouped{drawSystemId, drawDate,
  gameType, isNewEuroJackpotDraw, results[]}` → `ListItemModel{resultsJson (5 liczb), specialResults (2 liczby)}`.
- **Brak kwot:** API nie podaje kumulacji ani wygranych – pola kumulacji w aplikacji zostają puste (można je uzupełnić importem CSV).
- `isNewEuroJackpotDraw` (losowania po 25.03.2022) służy jako kontrola krzyżowa okresu zasad – niezgodność jest
  zgłaszana w logu, a o poprawności rekordu decyduje walidacja liczb.
- Publiczne `www.lotto.pl/api/…` (używane przez stronę WWW) jest zablokowane w robots.txt i **nie jest używane**.
- Szablony ścieżek można zmienić bez zmian w kodzie: zmienne repozytorium `LOTTO_HISTORY_TEMPLATE`
  i `LOTTO_LATEST_TEMPLATE` (GitHub Actions) albo *Ustawienia → zaawansowane* w aplikacji.

## 2. Konfiguracja automatycznej aktualizacji (zalecane – działa bez włączonego telefonu)

1. GitHub → repozytorium `Eurojackpot-intelligence` → **Settings → Secrets and variables → Actions**.
2. **New repository secret**: nazwa `LOTTO_API_KEY`, wartość: Twój klucz. Zapisz.
   Sekret jest szyfrowany przez GitHub, niewidoczny w logach i niedostępny dla forków.
3. (Opcjonalnie) zakładka **Variables** → `LOTTO_HISTORY_TEMPLATE` / `LOTTO_LATEST_TEMPLATE` – jeśli ścieżka API różni się od domyślnej.
4. **Actions → „Aktualizacja wyników i uczenie” → Run workflow** – pierwsze uruchomienie pobiera całe archiwum API
   stronami (ok. 11 zapytań, kilkanaście sekund).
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
| `pobrano 0 losowań` | API zwróciło 404 („Nie znaleziono gry”) – sprawdź szablon w zmiennej `LOTTO_HISTORY_TEMPLATE`. |
| `pobrano 0 losowań` bez błędów | Odpowiedź ma inną strukturę pól – zgłoś przykładową odpowiedź (bez klucza), parser jest w `pwa/js/core/data.js` → `parseLottoJson`. |

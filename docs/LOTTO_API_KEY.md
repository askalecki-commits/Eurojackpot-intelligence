# Klucz API LOTTO – uzyskanie i konfiguracja

Aplikacja pobiera wyniki z **oficjalnego API Totalizatora Sportowego (LOTTO)**: `https://developers.lotto.pl`.
Klucz jest **bezpłatny**, ale wydaje go LOTTO – nie można go wygenerować automatycznie.
Bez klucza aplikacja działa w pełni na danych zaimportowanych z pliku CSV/JSON.

## 1. Uzyskanie klucza

1. Wejdź na **https://developers.lotto.pl/** (portal deweloperski LOTTO).
2. Złóż wniosek o dostęp do API (formularz / kontakt podany na portalu; ogólny kontakt LOTTO: https://www.lotto.pl/kontakt).
   W treści napisz krótko: *„Proszę o klucz do API wyników losowań (Eurojackpot) do prywatnej, niekomercyjnej aplikacji analitycznej.”*
3. Klucz otrzymasz od LOTTO (zwykle e-mailem). Traktuj go jak hasło – nie publikuj go w kodzie ani w zgłoszeniach.

> Zweryfikowane (10.12.2026): adres bazowy `https://developers.lotto.pl`, klucz przekazywany w nagłówku HTTP `secret`,
> ścieżki wyników zaczynają się od `/api/open/v1/lotteries/draw-results`. Dokładnej ścieżki dla Eurojackpot nie da się
> potwierdzić bez klucza (dokumentacja Swagger jest dostępna po zalogowaniu). Domyślny szablon w aplikacji:
> `/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot&drawDate={date}&index={index}&size={size}&sort=DrawSystemId&order=DESC`
> Jeśli Swagger pokaże inną ścieżkę – zmień ją w miejscach opisanych niżej (bez zmian w kodzie).
> Publiczne `www.lotto.pl/api/…` (używane przez stronę WWW) jest zablokowane w robots.txt i **nie jest używane**.

## 2. Konfiguracja automatycznej aktualizacji (zalecane – działa bez włączonego telefonu)

1. GitHub → repozytorium `eurojackpot-intelligence` → **Settings → Secrets and variables → Actions**.
2. **New repository secret**: nazwa `LOTTO_API_KEY`, wartość: Twój klucz. Zapisz.
   Sekret jest szyfrowany przez GitHub, niewidoczny w logach i niedostępny dla forków.
3. (Opcjonalnie) zakładka **Variables** → `LOTTO_HISTORY_TEMPLATE` – jeśli ścieżka API różni się od domyślnej.
4. **Actions → „Aktualizacja wyników i uczenie” → Run workflow** – pierwsze uruchomienie pobierze całą historię od 2012 r.
   Kolejne uruchamiają się same: wtorek i piątek 21:30 UTC oraz rano następnego dnia (ponowna próba).
5. Sprawdź log kroku *„Pobranie wyników”*: powinien pokazać liczbę pobranych losowań (ok. 1000+) i wynik cyklu uczenia.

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
| `API LOTTO: HTTP 401/403` | Nieprawidłowy lub nieaktywny klucz. |
| `API LOTTO: HTTP 404` | Inna ścieżka – ustaw zmienną `LOTTO_HISTORY_TEMPLATE` wg Swaggera. |
| `pobrano 0 losowań` | Odpowiedź ma inną strukturę pól – zgłoś przykładową odpowiedź (bez klucza), parser jest w `pwa/js/core/data.js` → `parseLottoJson`. |

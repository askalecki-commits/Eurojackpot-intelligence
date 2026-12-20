# Instalacja na iPhonie – krok po kroku (bez Maca)

Są dwie drogi. **Droga A (PWA)** działa od razu i bez żadnych kont ani opłat. **Droga B (natywna aplikacja iOS)**
wymaga płatnego konta Apple Developer – Apple nie pozwala instalować własnych aplikacji na iPhonie bez podpisu.

---

## Droga A – PWA (zalecana, 2 minuty)

PWA to ta sama aplikacja (te same algorytmy co w wersji iOS – zgodność sprawdzają testy), uruchamiana z ekranu
początkowego jak zwykła aplikacja, z ikoną, pełnym ekranem i pracą offline.

1. Na iPhonie otwórz **Safari** (nie Chrome – na iOS tylko Safari instaluje PWA z pełnymi uprawnieniami) i wejdź na:
   **https://askalecki-commits.github.io/Eurojackpot-intelligence/**
2. Stuknij **Udostępnij** (kwadrat ze strzałką) → **Do ekranu początkowego** → **Dodaj**.
3. Uruchom aplikację z ikony **EJ Intelligence**.
4. Dane:
   - prawdziwe wyniki (pełna historia od 2012 r.) pojawiają się same, **bez żadnego klucza** – aplikacja przy każdym
     uruchomieniu pobiera plik wyników, który GitHub Actions aktualizuje po każdym losowaniu z oficjalnego archiwum
     LOTTO Bayern; klucz LOTTO (patrz [LOTTO_API_KEY.md](LOTTO_API_KEY.md)) jest opcjonalny,
   - albo: *Historia losowań → Importuj CSV/JSON* (plik z innego źródła),
   - albo, tylko do wypróbowania: *Pulpit → Wczytaj przykładowe dane SYNTETYCZNE* (wyraźnie oznaczone, zostaną zastąpione prawdziwymi).
5. Przy pierwszym uruchomieniu aplikacja proponuje **utworzenie konta (login + hasło)**. Dane na telefonie są wtedy
   szyfrowane, a aplikacja pyta o hasło przy każdym uruchomieniu i po 5 minutach w tle. Logowanie można też włączyć
   później: *Więcej → Ustawienia → Logowanie*. Hasła nie da się odzyskać – zapisz je np. w menedżerze haseł iPhone'a
   (Safari zaproponuje to sam). Strona i wyniki losowań są publiczne; logowanie chroni Twoje dane na telefonie.
6. (Opcjonalnie, bez logowania) *Więcej → Ustawienia → Blokada Face ID*.

Co warto wiedzieć:
- Wszystkie dane (zestawy, budżet, ustawienia) są zapisane **tylko na telefonie** (IndexedDB). Zrób kopię:
  *Ustawienia → Eksportuj kopię* i zachowaj plik w iCloud Drive / Plikach.
- iOS może usunąć dane stron nieużywanych przez wiele tygodni, jeśli PWA **nie** jest dodana do ekranu początkowego –
  dlatego instaluj ją przez „Do ekranu początkowego”.
- Ciężkie obliczenia (backtest, Monte Carlo 1 mln, głęboka analiza) działają w tle aplikacji (Web Worker) – zostaw ekran
  włączony; najlepiej podłącz ładowarkę.
- Samouczenie po każdym losowaniu wykonuje GitHub Actions (telefon nie musi być włączony). Prognozy są zapisywane
  przed losowaniem w łańcuchu SHA-256, a data commita w historii repozytorium jest niezależnym dowodem czasu zapisu.

---

## Droga B – natywna aplikacja iOS (SwiftUI)

Kod iOS jest kompilowany i testowany w GitHub Actions na macOS (workflow **iOS build & tests**): testy rdzenia
(`swift test`), testy jednostkowe i UI na symulatorze oraz kompilacja na urządzenie (arm64) z artefaktem
`EuroJackpotIntelligence-unsigned.ipa`.

Aby zainstalować ją na iPhonie, potrzebujesz podpisu Apple. Opcje:

| Opcja | Koszt | Uwagi |
|---|---|---|
| **TestFlight** (zalecana) | Apple Developer Program 99 USD/rok | Instalacja przez aplikację TestFlight, aktualizacje automatyczne, podpis wykonuje CI. |
| Sideloading niepodpisanego `.ipa` (AltStore / Sideloadly z darmowym Apple ID) | 0 zł | Wymaga komputera z Windows/macOS z narzędziem do sideloadingu; podpis ważny 7 dni, trzeba odnawiać. |

### TestFlight bez Maca – konfiguracja jednorazowa

1. Zapisz się do **Apple Developer Program**: https://developer.apple.com/programs/ (99 USD/rok).
2. **App Store Connect → Użytkownicy i dostęp → Integracje → Klucze API** → wygeneruj klucz z rolą *App Manager*.
   Zanotuj *Issuer ID*, *Key ID* i pobierz plik `.p8`.
3. **App Store Connect → Aplikacje → +** → nowa aplikacja z identyfikatorem pakietu `com.eurojackpotintelligence.app`
   (lub własnym – wtedy zmień `PRODUCT_BUNDLE_IDENTIFIER` w `project.yml`).
4. W repozytorium: **Settings → Secrets and variables → Actions** dodaj sekrety:
   `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (zawartość pliku .p8), `APPLE_TEAM_ID` (10 znaków z developer.apple.com → Membership).
5. Uruchom workflow **TestFlight** (Actions → TestFlight → Run workflow). CI zbuduje archiwum, Xcode automatycznie
   utworzy certyfikat i profil (podpisywanie zarządzane przez klucz API), a build trafi do TestFlight.
6. Na iPhonie zainstaluj aplikację **TestFlight** z App Store i przyjmij zaproszenie (App Store Connect → TestFlight →
   Testerzy wewnętrzni → dodaj swój Apple ID).

> Ten workflow nie mógł zostać przetestowany bez konta Apple Developer – zostanie zweryfikowany przy pierwszym uruchomieniu
> z Twoimi sekretami. Wszystkie pozostałe kroki CI są sprawdzane przy każdym commicie.

---

## Bezpieczeństwo

- Brak kluczy w kodzie: klucz LOTTO i klucze Apple są wyłącznie w zaszyfrowanych sekretach GitHub.
- Brak konta, analityki i reklam; dane finansowe (budżet) nigdy nie opuszczają telefonu.
- Połączenia wyłącznie HTTPS; polityka CSP strony zezwala tylko na własne pliki i `developers.lotto.pl`.

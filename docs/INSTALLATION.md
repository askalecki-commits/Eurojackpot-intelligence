# Instalacja, uruchomienie i dystrybucja

## Wymagania
- macOS 14+ z **Xcode 15.3+** (zalecany Xcode 16), iOS 17+ na urządzeniu.
- Homebrew (`/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"`).
- Konto Apple ID (instalacja na własnym iPhonie) lub Apple Developer Program (TestFlight / App Store).

## 1. Wygenerowanie projektu Xcode
```bash
cd EuroJackpotIntelligence
./scripts/bootstrap.sh          # = brew install xcodegen; xcodegen generate; swift test (EJCore)
```
Powstaje `EuroJackpotIntelligence.xcodeproj` (aplikacja + testy + pakiet lokalny EJCore).

## 2. Symulator
1. Xcode → schemat **EuroJackpotIntelligence** → cel np. *iPhone 16*.
2. ⌘R (uruchom) / ⌘U (testy jednostkowe i UI).
3. Bez klucza API: zakładka *Historia losowań* → ⋯ → *Importuj CSV/JSON*.

## 3. Podpisywanie i instalacja na fizycznym iPhonie
1. Xcode → Settings → Accounts → dodaj Apple ID.
2. Projekt → target *EuroJackpotIntelligence* → **Signing & Capabilities** → zaznacz *Automatically manage signing*, wybierz **Team**.
   Jeśli identyfikator jest zajęty, zmień `PRODUCT_BUNDLE_IDENTIFIER` (np. `com.twojenazwisko.ejintelligence`) – także w `project.yml`.
3. Capabilities: *Background Modes* (Background fetch, Background processing) są zadeklarowane w `Info.plist`.
4. Podłącz iPhone kablem (lub Wi-Fi), na iPhonie włącz **Ustawienia → Prywatność i ochrona → Tryb dewelopera** (iOS 16+), uruchom ⌘R.
5. Przy darmowym koncie aplikacja działa 7 dni (potem ponowna instalacja z Xcode); w Developer Program – rok.

## 4. Klucz API lotto.pl
Klucz jest bezpłatny: zgłoszenie przez https://developers.lotto.pl/ (formularz kontaktowy LOTTO). Wpisz go w
*Ustawienia → Źródło danych* – zostanie zapisany w pęku kluczy. Po otrzymaniu klucza sprawdź w Swaggerze API, czy ścieżka
historii zgadza się z domyślnym szablonem; jeśli nie – popraw ją w *Zaawansowane: punkt końcowy API*.
Alternatywnie: `LOTTO_API_KEY=… python -m ej_analytics.fetch eurojackpot.csv` i import pliku.

## 5. TestFlight
1. Apple Developer Program → App Store Connect → *Moje aplikacje* → **+** → nowa aplikacja z tym samym Bundle ID.
2. Xcode: cel *Any iOS Device (arm64)* → Product → **Archive** → Organizer → **Distribute App** → *App Store Connect* → Upload.
3. App Store Connect → TestFlight → wypełnij *Test Information*, dodaj testerów wewnętrznych (do 100) lub grupę zewnętrzną (wymaga przeglądu Beta App Review).
4. `ITSAppUsesNonExemptEncryption = NO` jest już ustawione (aplikacja używa tylko standardowego HTTPS).
5. Kategoria i opis: aplikacja analityczna, która nie sprzedaje zakładów i nie obsługuje płatności – podkreśl to w opisie i notatkach dla recenzenta; przed publikacją w App Store sprawdź aktualne wytyczne Apple dotyczące treści związanych z grami losowymi.

## 6. Praca na Windowsie (zdalny macOS)
Aplikacji iOS nie da się zbudować na Windowsie. Opcje:
- **GitHub Actions** (w repozytorium: `.github/workflows/ios.yml`) – runner `macos-15` buduje projekt i uruchamia testy na symulatorze. Do dystrybucji dodaj sekrety: certyfikat `.p12` (Apple Distribution) + hasło, profil provisioningowy, klucz API App Store Connect – i krok `xcodebuild archive` / `-exportArchive` lub fastlane `match` + `pilot`.
- **Chmurowy Mac** (MacStadium, AWS EC2 Mac, MacinCloud) – połączenie VNC/SSH, dalej jak w punktach 1–5.
- **Xcode Cloud** – wymaga Developer Program; workflow „Archive → TestFlight”.

Wymagania podpisywania: certyfikat *Apple Development* (instalacja deweloperska) lub *Apple Distribution* (TestFlight/App Store),
profil provisioningowy dla Bundle ID, urządzenia zarejestrowane w profilu (dla ad hoc). Klucze prywatne przechowuj wyłącznie
w sekretach CI / pęku kluczy – nigdy w repozytorium.

## 7. Aktualizacja aplikacji
1. Zwiększ `MARKETING_VERSION` (np. 1.0.1) i `CURRENT_PROJECT_VERSION` w `project.yml`, `xcodegen generate`.
2. Zbuduj i zainstaluj (⌘R) lub zarchiwizuj i prześlij do TestFlight.
3. Dane użytkownika (SwiftData, pamięć AI w Application Support, Keychain) są zachowywane między wersjami. Przed dużą aktualizacją wykonaj *Ustawienia → Eksportuj kopię*.
4. Zmiany schematu SwiftData: dodawaj pola opcjonalne lub z wartością domyślną (migracja lekka); `LearningState.schemaVersion` służy do migracji pamięci AI.

## 8. Moduł Python
```bash
cd analytics && python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
python -m pytest -q tests                       # 48 testów
python scripts/run_experiments.py [plik.csv]    # porównanie modeli, w tym GBM i MLP
pip install "scikit-learn==1.5.2" coremltools && python -m ej_analytics.coreml_export plik.csv NumberRF.mlmodel
```

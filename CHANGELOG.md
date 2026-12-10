# Changelog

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

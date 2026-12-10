// Walk-forward backtesting – port EJCore/Backtest. Model w kroku t widzi wyłącznie losowania [0, t).
import { mean, sd, meanCI, quantile, pairedOneSidedP, holm } from './math.js';
import { rulesById, tierOf, expectedMainHits } from './rules.js';
import { makeModel, ticketsFrom, uniformDist, brierMain, FAMILIES } from './models.js';
import { Rng, uniformSubset, hashString } from './rng.js';

export const DEFAULT_BACKTEST = { testDraws: 200, range: null, ticketsPerDraw: 10, randomRepetitions: 200, minHistory: 100, refitEvery: 1, seed: 20120323 };

export function targetRange(n, c) {
  if (c.range) return [Math.max(c.minHistory, c.range[0]), Math.min(n, c.range[1])];
  const lo = Math.max(c.minHistory, n - c.testDraws);
  return [lo, Math.max(lo, n)];
}

export function evaluate(model, draws, config = {}, onProgress = null, isCancelled = () => false) {
  const c = { ...DEFAULT_BACKTEST, ...config };
  const [lo, hi] = targetRange(draws.length, c);
  const rng = new Rng((c.seed ^ hashString(model.fingerprint)) >>> 0);
  const perDraw = [], bM = [], bU = [], hitDist = new Array(6).fill(0), tiers = new Array(13).fill(0), cumulative = [], targets = [];
  let euroHits = 0, euroTickets = 0, cached = null, since = Infinity;
  for (let t = lo; t < hi; t++) {
    if (isCancelled()) break;
    const target = draws[t], rules = rulesById(target.ruleSetId);
    if (!rules) continue;
    if (since >= c.refitEvery || !cached || cached.ruleSetId !== rules.id) {
      cached = model.distribution(draws.slice(0, t), rules); // ścisłe odcięcie – brak wycieku danych
      since = 0;
    }
    since++;
    const tickets = ticketsFrom(cached, c.ticketsPerDraw, rng);
    const tm = new Set(target.main), te = new Set(target.euro);
    let hs = 0;
    for (const tk of tickets) {
      const h = tk.main.filter((x) => tm.has(x)).length, he = tk.euro.filter((x) => te.has(x)).length;
      hs += h; hitDist[h]++; euroHits += he; euroTickets++; tiers[tierOf(h, he)]++;
    }
    perDraw.push(tickets.length ? hs / tickets.length : 0);
    bM.push(brierMain(cached, target));
    bU.push(brierMain(uniformDist(rules), target));
    cumulative.push(mean(perDraw));
    targets.push(target);
    if (onProgress) onProgress((t - lo + 1) / Math.max(1, hi - lo));
  }
  const expected = expectedMainHits(), meanHits = mean(perDraw);
  // rozkład referencyjny: generator losowy powtórzony R razy na tych samych losowaniach, z tą samą liczbą zestawów
  const nullRng = new Rng((c.seed + 0xA5A5) >>> 0), nullMeans = [];
  for (let r = 0; r < c.randomRepetitions; r++) {
    let total = 0;
    for (const d of targets) { const s = new Set(d.main); for (let k = 0; k < c.ticketsPerDraw; k++) total += uniformSubset(5, 50, nullRng).filter((x) => s.has(x)).length; }
    nullMeans.push(total / Math.max(1, targets.length * c.ticketsPerDraw));
  }
  const empiricalP = (nullMeans.filter((m) => m >= meanHits).length + 1) / (nullMeans.length + 1);
  const diffs = bM.map((v, i) => v - bU[i]);
  const brierP = pairedOneSidedP(diffs);
  const mBM = mean(bM), mBU = mean(bU);
  const step = Math.max(1, Math.floor(cumulative.length / 200));
  return {
    fingerprint: model.fingerprint, family: model.family, name: FAMILIES[model.family].name, testedDraws: perDraw.length, ticketsPerDraw: c.ticketsPerDraw,
    firstDay: targets[0]?.date ?? null, lastDay: targets[targets.length - 1]?.date ?? null,
    meanMainHits: meanHits, meanMainHitsCI: meanCI(perDraw), expectedMainHits: expected, meanEuroHits: euroTickets ? euroHits / euroTickets : 0,
    hitDistribution: hitDist, tierCounts: tiers, brier: mBM, brierUniform: mBU, brierSkill: mBU > 0 ? 1 - mBM / mBU : 0,
    brierDiffCI: meanCI(diffs), differenceVsRandom: meanHits - expected,
    nullMean: mean(nullMeans), nullSD: sd(nullMeans), null95: { lower: quantile(nullMeans, 0.025), upper: quantile(nullMeans, 0.975) },
    brierP, hitsEmpiricalP: empiricalP, holmP: 1, significant: false,
    cumulative: cumulative.filter((_, i) => i % step === 0),
  };
}

export function finalize(results, config, alpha = 0.05) {
  const cand = results.map((r, i) => i).filter((i) => results[i].family !== 'uniform');
  const adj = holm(cand.map((i) => results[i].brierP));
  cand.forEach((i, j) => { results[i].holmP = adj[j]; results[i].significant = adj[j] < alpha && results[i].meanMainHits >= results[i].expectedMainHits; });
  const winners = cand.filter((i) => results[i].significant).sort((a, b) => results[b].brierSkill - results[a].brierSkill);
  const rec = winners.length ? results[winners[0]] : null;
  const verdict = rec
    ? `Model ${rec.name} wykazał istotną statystycznie przewagę nad generatorem losowym (Brier skill ${(rec.brierSkill * 100).toFixed(4)}%, p Holma = ${rec.holmP.toFixed(4)}) na ${rec.testedDraws} losowaniach poza zbiorem treningowym. Wynik wymaga potwierdzenia prospektywnego na przyszłych losowaniach.`
    : 'Żaden model nie wykazał wiarygodnej przewagi nad generatorem losowym (po korekcie Holma). Metodą domyślną pozostaje generator losowy. Jest to zgodne z założeniem, że losowania są niezależne.';
  const ranking = [...results].sort((a, b) => b.brierSkill - a.brierSkill || b.meanMainHits - a.meanMainHits);
  return { config, createdAt: new Date().toISOString(), results, ranking, anyBeatsRandom: !!rec, recommended: rec ? rec.fingerprint : 'uniform()', recommendedFamily: rec ? rec.family : 'uniform', verdict };
}

export function compare(configs, draws, config = {}, alpha = 0.05, onProgress = null, isCancelled = () => false) {
  const c = { ...DEFAULT_BACKTEST, ...config };
  const results = configs.map((mc, i) => evaluate(makeModel(mc), draws, c, onProgress ? (p) => onProgress((i + p) / configs.length, mc.family) : null, isCancelled));
  return finalize(results, c, alpha);
}

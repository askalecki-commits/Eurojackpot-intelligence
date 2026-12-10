// Analiza statystyczna – port EJCore/Stats. Liczby dodatkowe analizowane wyłącznie w obrębie jednego okresu zasad.
import { chiSquareSF, wilson, hypergeometric, choose, benjaminiHochberg, holm, poissonTwoSided, mean, autocorrelation, twoSidedNormalP } from './math.js';
import { CURRENT, RULES } from './rules.js';

export const WINDOWS = [10, 25, 50, 100, 250, 500, null];

export function frequencyOf(sets, poolSize, picks) {
  const counts = new Array(poolSize + 1).fill(0);
  for (const s of sets) for (const x of s) if (x >= 1 && x <= poolSize) counts[x]++;
  const n = sets.length, p = picks / poolSize, expected = n * p, sdv = Math.sqrt(n * p * (1 - p));
  let chi = 0;
  const numbers = [];
  for (let k = 1; k <= poolSize; k++) {
    const c = counts[k];
    if (expected > 0) chi += (c - expected) ** 2 / expected;
    numbers.push({ number: k, count: c, expected, z: sdv > 0 ? (c - expected) / sdv : 0, rate: n ? c / n : 0, ci: wilson(c, n), theoretical: p });
  }
  // korekta (K−1)/(K−k) dla losowania bez zwracania
  const df = poolSize - 1, chiAdj = chi * (poolSize - 1) / (poolSize - picks);
  return { drawCount: n, numbers, chiSquare: chiAdj, df, pValue: n > 0 ? chiSquareSF(chiAdj, df) : 1 };
}

export function frequencyMain(draws, lastN = null) {
  const w = lastN ? draws.slice(-lastN) : draws;
  return { ...frequencyOf(w.map((d) => d.main), 50, 5), window: lastN };
}
export function frequencyEuro(draws, rules = CURRENT, lastN = null) {
  const era = draws.filter((d) => d.ruleSetId === rules.id);
  const w = lastN ? era.slice(-lastN) : era;
  return { ...frequencyOf(w.map((d) => d.euro), rules.euroMax, rules.euroCount), window: lastN, ruleSetId: rules.id };
}

export const GAMBLER_NOTE = 'Długa nieobecność liczby NIE zwiększa prawdopodobieństwa jej wylosowania – losowania są niezależne. Ranking „gorących” i „zimnych” liczb opisuje przeszłość, a nie przyszłość.';

export function hotCold(sets, poolSize, picks, window = 25) {
  const n = sets.length, w = Math.min(window, n), recent = sets.slice(n - w);
  const p = picks / poolSize, expR = w * p, sdR = Math.sqrt(w * p * (1 - p));
  const rc = new Array(poolSize + 1).fill(0), tc = new Array(poolSize + 1).fill(0), last = new Array(poolSize + 1).fill(-1);
  const gaps = Array.from({ length: poolSize + 1 }, () => []);
  recent.forEach((s) => s.forEach((x) => { if (x <= poolSize) rc[x]++; }));
  sets.forEach((s, i) => s.forEach((x) => {
    if (x > poolSize) return;
    tc[x]++;
    if (last[x] >= 0) gaps[x].push(i - last[x]);
    last[x] = i;
  }));
  const entries = [];
  for (let k = 1; k <= poolSize; k++) {
    const since = last[k] >= 0 ? n - 1 - last[k] : null;
    entries.push({ number: k, recentCount: rc[k], recentExpected: expR, z: sdR > 0 ? (rc[k] - expR) / sdR : 0,
      since, longestGap: Math.max(gaps[k].length ? Math.max(...gaps[k]) : 0, since ?? n), meanGap: gaps[k].length ? mean(gaps[k]) : null,
      expectedGap: poolSize / picks, rateChange: (w ? rc[k] / w : 0) - (n ? tc[k] / n : 0) });
  }
  const fr = frequencyOf(recent, poolSize, picks);
  return {
    window: w, entries, windowPValue: fr.pValue, note: GAMBLER_NOTE,
    hot: [...entries].sort((a, b) => b.z - a.z || a.number - b.number),
    cold: [...entries].sort((a, b) => a.z - b.z || a.number - b.number),
    overdue: [...entries].sort((a, b) => (b.since ?? 1e9) - (a.since ?? 1e9)),
  };
}

export function cooccurrence(draws, lastN = null, euroRules = CURRENT) {
  const w = lastN ? draws.slice(-lastN) : draws;
  const n = w.length, K = 50;
  const m = Array.from({ length: K + 1 }, () => new Array(K + 1).fill(0));
  const triples = new Map();
  for (const d of w) {
    const s = d.main;
    for (let i = 0; i < s.length; i++) for (let j = i + 1; j < s.length; j++) {
      m[s[i]][s[j]]++; m[s[j]][s[i]]++;
      for (let l = j + 1; l < s.length; l++) { const key = `${s[i]}-${s[j]}-${s[l]}`; triples.set(key, (triples.get(key) || 0) + 1); }
    }
  }
  const ePair = n * 20 / 2450; // P(para) = 5·4/(50·49)
  let pairs = [];
  for (let a = 1; a < K; a++) for (let b = a + 1; b <= K; b++) {
    const c = m[a][b];
    pairs.push({ a, b, count: c, expected: ePair, lift: ePair > 0 ? c / ePair : 0, p: poissonTwoSided(c, ePair) });
  }
  const adj = benjaminiHochberg(pairs.map((x) => x.p));
  pairs.forEach((x, i) => { x.q = adj[i]; });
  const eTriple = n * 60 / 117600;
  const topTriples = [...triples.entries()].sort((x, y) => y[1] - x[1] || (x[0] < y[0] ? -1 : 1)).slice(0, 20)
    .map(([k, c]) => ({ numbers: k.split('-').map(Number), count: c, expected: eTriple }));
  const combos = new Map();
  w.forEach((d) => { const k = d.main.join('-'); combos.set(k, (combos.get(k) || 0) + 1); });
  const era = w.filter((d) => d.ruleSetId === euroRules.id);
  const E = euroRules.euroMax, eEuro = era.length / choose(E, 2);
  const ec = new Map();
  era.forEach((d) => { const k = d.euro.join('-'); ec.set(k, (ec.get(k) || 0) + 1); });
  let euroPairs = [];
  for (let a = 1; a < E; a++) for (let b = a + 1; b <= E; b++) {
    const c = ec.get(`${a}-${b}`) || 0;
    euroPairs.push({ a, b, count: c, expected: eEuro, lift: eEuro > 0 ? c / eEuro : 0, p: poissonTwoSided(c, eEuro) });
  }
  const eAdj = benjaminiHochberg(euroPairs.map((x) => x.p));
  euroPairs.forEach((x, i) => { x.q = eAdj[i]; });
  const byCount = [...pairs].sort((x, y) => y.count - x.count || x.a - y.a || x.b - y.b);
  return {
    drawCount: n, matrix: m, expectedPair: ePair, topPairs: byCount.slice(0, 20), bottomPairs: byCount.slice(-20).reverse(),
    topTriples, expectedTriple: eTriple, significantPairs: adj.filter((q) => q < 0.05).length,
    repeatedCombinations: [...combos.entries()].filter(([, c]) => c > 1).map(([k]) => k),
    euroPairs: euroPairs.sort((x, y) => y.count - x.count), euroRuleSetId: euroRules.id,
  };
}

export function goodnessOfFit(name, categories, observed, probabilities) {
  const n = observed.reduce((a, b) => a + b, 0);
  const obs = [], exp = [];
  let aO = 0, aE = 0;
  observed.forEach((o, i) => { aO += o; aE += probabilities[i] * n; if (aE >= 5) { obs.push(aO); exp.push(aE); aO = 0; aE = 0; } });
  if (aE > 0 || aO > 0) { if (!exp.length) { obs.push(aO); exp.push(aE); } else { obs[obs.length - 1] += aO; exp[exp.length - 1] += aE; } }
  let chi = 0;
  obs.forEach((o, i) => { if (exp[i] > 0) chi += (o - exp[i]) ** 2 / exp[i]; });
  const df = Math.max(1, obs.length - 1);
  return { name, categories, observed, probabilities, chiSquare: chi, df, pValue: n > 0 && obs.length > 1 ? chiSquareSF(chi, df) : 1 };
}

let SUM_DIST = null;
/** Dokładny rozkład sumy 5 liczb z 1..50 (programowanie dynamiczne). */
export function sumDistribution() {
  if (SUM_DIST) return SUM_DIST;
  const N = 50, k = 5, maxS = 240;
  const dp = Array.from({ length: k + 1 }, () => new Array(maxS + 1).fill(0));
  dp[0][0] = 1;
  for (let x = 1; x <= N; x++) for (let c = k; c >= 1; c--) for (let s = maxS; s >= x; s--) dp[c][s] += dp[c - 1][s - x];
  const total = choose(N, k);
  SUM_DIST = dp[k].map((v) => v / total);
  return SUM_DIST;
}
export const SUM_EDGES = [15, 90, 105, 115, 125, 135, 145, 160, 241];

export function structure(draws) {
  const hyper = [0, 1, 2, 3, 4, 5].map((k) => hypergeometric(k, 50, 25, 5));
  const even = new Array(6).fill(0), low = new Array(6).fill(0), dec = new Array(5).fill(0), cons = [0, 0], rep = new Array(6).fill(0);
  const sums = [], spacingHist = new Array(46).fill(0);
  let prev = null, spacingSum = 0, spacingN = 0;
  for (const d of draws) {
    const s = d.main;
    even[s.filter((x) => x % 2 === 0).length]++;
    low[s.filter((x) => x <= 25).length]++;
    s.forEach((x) => dec[Math.min(4, Math.floor((x - 1) / 10))]++);
    let hasC = false;
    for (let i = 1; i < s.length; i++) { const g = s[i] - s[i - 1]; if (g === 1) hasC = true; spacingSum += g; spacingN++; if (g < 46) spacingHist[g]++; }
    cons[hasC ? 1 : 0]++;
    sums.push(s.reduce((a, b) => a + b, 0));
    if (prev) rep[s.filter((x) => prev.has(x)).length]++;
    prev = new Set(s);
  }
  const pNoC = choose(46, 5) / choose(50, 5);
  const L6 = [0, 1, 2, 3, 4, 5].map(String);
  const sd = sumDistribution();
  const bObs = new Array(SUM_EDGES.length - 1).fill(0), bP = [], bL = [];
  for (let b = 0; b < SUM_EDGES.length - 1; b++) {
    let p = 0; for (let s = SUM_EDGES[b]; s < SUM_EDGES[b + 1]; s++) p += sd[s] || 0;
    bP.push(p); bL.push(`${SUM_EDGES[b]}–${SUM_EDGES[b + 1] - 1}`);
  }
  sums.forEach((s) => { const b = SUM_EDGES.findIndex((e, i) => i < SUM_EDGES.length - 1 && s >= e && s < SUM_EDGES[i + 1]); if (b >= 0) bObs[b]++; });
  const theoVar = sd.reduce((a, p, s) => a + p * (s - 127.5) ** 2, 0);
  const res = {
    drawCount: draws.length,
    evenOdd: goodnessOfFit('parzyste/nieparzyste', L6, even, hyper),
    lowHigh: goodnessOfFit('niskie (1–25)/wysokie', L6, low, hyper),
    sumBuckets: goodnessOfFit('suma liczb', bL, bObs, bP),
    decades: goodnessOfFit('dziesiątki', ['1–10', '11–20', '21–30', '31–40', '41–50'], dec, [0.2, 0.2, 0.2, 0.2, 0.2]),
    consecutive: goodnessOfFit('liczby kolejne', ['brak', '≥1 para'], cons, [pNoC, 1 - pNoC]),
    repeats: goodnessOfFit('powtórzenia z poprzedniego', L6, rep, [0, 1, 2, 3, 4, 5].map((k) => hypergeometric(k, 50, 5, 5))),
    sums, meanSum: mean(sums), theoreticalMeanSum: 127.5, theoreticalSumSD: Math.sqrt(theoVar),
    meanSpacing: spacingN ? spacingSum / spacingN : 0, theoreticalMeanSpacing: 51 / 6, spacingHist,
  };
  res.all = [res.evenOdd, res.lowHigh, res.sumBuckets, res.decades, res.consecutive, res.repeats];
  return res;
}

export function runsTest(bits) {
  const n1 = bits.filter(Boolean).length, n0 = bits.length - n1;
  if (!n1 || !n0) return { z: 0, p: 1 };
  let runs = 1;
  for (let i = 1; i < bits.length; i++) if (bits[i] !== bits[i - 1]) runs++;
  const n = n0 + n1, mu = 2 * n0 * n1 / n + 1, v = 2 * n0 * n1 * (2 * n0 * n1 - n) / (n * n * (n - 1));
  if (v <= 0) return { z: 0, p: 1 };
  const z = (runs - mu) / Math.sqrt(v);
  return { z, p: twoSidedNormalP(z) };
}

export function ljungBox(xs, h) {
  const n = xs.length;
  if (n <= h + 2) return { q: 0, p: 1, acf: [] };
  let q = 0; const acf = [];
  for (let k = 1; k <= h; k++) { const r = autocorrelation(xs, k); acf.push(r); q += r * r / (n - k); }
  q *= n * (n + 2);
  return { q, p: chiSquareSF(q, h), acf };
}

export function randomnessTests(draws) {
  const tests = [];
  for (const w of [null, 500, 100]) {
    const f = frequencyMain(draws, w);
    if (f.drawCount >= 20) tests.push({ name: `χ² liczby główne – ${w ? 'ostatnie ' + w : 'cała historia'}`, family: 'chi-kwadrat', statistic: f.chiSquare, p: f.pValue, detail: `df=${f.df}, n=${f.drawCount}` });
  }
  for (const r of RULES) {
    const f = frequencyEuro(draws, r);
    if (f.drawCount >= 20) tests.push({ name: `χ² liczby dodatkowe ${r.name}`, family: 'chi-kwadrat', statistic: f.chiSquare, p: f.pValue, detail: `df=${f.df}, n=${f.drawCount}` });
  }
  if (draws.length >= 30) for (let k = 1; k <= 50; k++) {
    const r = runsTest(draws.map((d) => d.main.includes(k)));
    tests.push({ name: `test serii – liczba ${k}`, family: 'test serii', statistic: r.z, p: r.p, detail: `z=${r.z.toFixed(2)}` });
  }
  if (draws.length >= 50) {
    const lb = ljungBox(draws.map((d) => d.main.reduce((a, b) => a + b, 0)), 10);
    tests.push({ name: 'Ljung–Box suma liczb (lag 1–10)', family: 'autokorelacja', statistic: lb.q, p: lb.p, detail: `ACF(1)=${(lb.acf[0] || 0).toFixed(3)}`, acf: lb.acf });
    for (let k = 1; k <= 50; k++) {
      const r = ljungBox(draws.map((d) => (d.main.includes(k) ? 1 : 0)), 5);
      tests.push({ name: `Ljung–Box liczba ${k} (lag 1–5)`, family: 'autokorelacja', statistic: r.q, p: r.p, detail: '' });
    }
  }
  if (draws.length >= 30) for (const c of structure(draws).all) tests.push({ name: `zgodność: ${c.name}`, family: 'struktura', statistic: c.chiSquare, p: c.pValue, detail: `df=${c.df}` });
  const ps = tests.map((t) => t.p), hp = holm(ps), bq = benjaminiHochberg(ps);
  tests.forEach((t, i) => { t.holm = hp[i]; t.bh = bq[i]; t.bonferroni = Math.min(1, t.p * ps.length); });
  const anomalies = tests.filter((t) => t.bh < 0.05).map((t) => ({ name: t.name, p: t.p, q: t.bh }));
  const nominal = tests.filter((t) => t.p < 0.05).length, expectedFP = 0.05 * tests.length;
  const conclusion = anomalies.length === 0
    ? `Brak odchyleń istotnych po korekcie wielokrotnego testowania. ${nominal} z ${tests.length} testów dało p<0,05 bez korekty, przy ok. ${expectedFP.toFixed(1)} oczekiwanych fałszywych alarmach – wynik zgodny z losowością.`
    : `Wykryto ${anomalies.length} anomalii po korekcie FDR. Anomalia w przeszłości nie oznacza możliwości przewidywania – Research Agent sprawdza, czy utrzymuje się w kolejnych losowaniach.`;
  return { drawCount: draws.length, tests, anomalies, nominal, expectedFP, conclusion };
}

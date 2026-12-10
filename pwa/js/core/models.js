// Modele predykcyjne – port EJCore/Models. Każdy model zwraca prawdopodobieństwa włączenia liczb
// (suma 5 dla liczb głównych i 2 dla dodatkowych). Model losowy: 0,1 dla każdej liczby głównej.
import { CURRENT } from './rules.js';
import { Rng, weightedSubset, hashString } from './rng.js';

export const FAMILIES = {
  uniform: { name: 'Uniform Random', limits: 'Model referencyjny. Przy uczciwej loterii żaden model nie może go trwale pokonać.' },
  frequency: { name: 'Historical Frequency', limits: 'Zakłada stałe, nierówne prawdopodobieństwa liczb. Przy losowaniu fizycznie uczciwym różnice częstości są szumem.' },
  wma: { name: 'Weighted Moving Average', limits: 'Liniowo waży ostatnie losowania – reaguje na krótkoterminowe fluktuacje, które przy niezależnych losowaniach nie mają mocy predykcyjnej.' },
  ewma: { name: 'Exponential Weighted', limits: 'Wykładnicze ważenie – jak WMA; parametr połowicznego zaniku łatwo przeuczyć na danych historycznych.' },
  bayesian: { name: 'Bayesian (Beta-Binomial EB)', limits: 'Empiryczny Bayes ściąga estymaty do rozkładu jednostajnego; jeśli dane nie wykazują nadmiernej zmienności, model staje się losowy.' },
  cooccurrence: { name: 'Co-occurrence / Markov', limits: 'Testuje zależność od poprzedniego losowania. Bardzo dużo parametrów → ryzyko przeuczenia.' },
  randomForest: { name: 'Random Forest', limits: 'Klasyfikator na cechach historycznych. Bez rzeczywistego sygnału uczy się szumu; wymaga ścisłej walidacji walk-forward.' },
  onlineLogistic: { name: 'Online Logistic (SGD)', limits: 'Uczenie przyrostowe – szybkie, ale liniowe; przy braku sygnału wagi dążą do zera.' },
  neuralNet: { name: 'Neural Network (MLP)', limits: 'Mała sieć MLP. Głębsze sieci (LSTM) nie są uzasadnione: ~1000 losowań to za mało danych, a sygnał jest zerowy.' },
  ensemble: { name: 'Ensemble', limits: 'Łączy modele składowe. Połączenie modeli bez przewagi nie tworzy przewagi.' },
};
export const HEAVY = new Set(['randomForest', 'onlineLogistic', 'neuralNet']);

// ---------- Konfiguracje ----------
export const fmtNum = (v) => { const s = Number(v).toPrecision(6); return String(parseFloat(s)); };
export function fingerprint(cfg) {
  const keys = Object.keys(cfg.params || {}).sort();
  const p = keys.map((k) => `${k}=${fmtNum(cfg.params[k])}`).join(',');
  const m = cfg.members && cfg.members.length ? '[' + cfg.members.map(fingerprint).join(';') + ']' : '';
  return `${cfg.family}(${p})${m}`;
}
export const cfg = (family, params = {}, members = []) => ({ family, params, members });
export const DEFAULTS = {
  uniform: cfg('uniform'),
  frequency: cfg('frequency', { window: 0, alpha: 20, shrink: 1 }),
  wma: cfg('wma', { window: 50, alpha: 10, shrink: 1 }),
  ewma: cfg('ewma', { halfLife: 30, alpha: 10, shrink: 1 }),
  bayesian: cfg('bayesian', { minStrength: 50, window: 0 }),
  cooccurrence: cfg('cooccurrence', { alpha: 50, window: 0, shrink: 1 }),
  randomForest: cfg('randomForest', { trees: 30, maxDepth: 5, minLeaf: 60, trainDraws: 250, shrink: 1, seed: 42 }),
  onlineLogistic: cfg('onlineLogistic', { learningRate: 0.02, l2: 0.001, trainDraws: 400, shrink: 1 }),
  neuralNet: cfg('neuralNet', { hidden: 12, learningRate: 0.01, epochs: 2, trainDraws: 250, shrink: 1, seed: 7 }),
  ensemble: cfg('ensemble', {}, [cfg('frequency', { window: 0, alpha: 20, shrink: 1 }), cfg('ewma', { halfLife: 30, alpha: 10, shrink: 1 }), cfg('bayesian', { minStrength: 50, window: 0 })]),
};
export const defaultConfigs = () => Object.values(DEFAULTS).map((c) => structuredClone(c));
export const SEARCH_SPACE = {
  uniform: {}, ensemble: {},
  frequency: { window: [0, 500], alpha: [1, 200], shrink: [0, 1] },
  wma: { window: [10, 300], alpha: [1, 200], shrink: [0, 1] },
  ewma: { halfLife: [3, 200], alpha: [1, 200], shrink: [0, 1] },
  bayesian: { minStrength: [5, 2000], window: [0, 800] },
  cooccurrence: { alpha: [5, 500], window: [0, 800], shrink: [0, 1] },
  randomForest: { trees: [10, 60], maxDepth: [2, 8], minLeaf: [20, 200], trainDraws: [100, 400] },
  onlineLogistic: { learningRate: [0.001, 0.2], l2: [0, 0.1], trainDraws: [100, 600] },
  neuralNet: { hidden: [4, 24], learningRate: [0.001, 0.1], epochs: [1, 6], trainDraws: [100, 400] },
};
export const INTEGER_PARAMS = new Set(['window', 'trees', 'maxDepth', 'minLeaf', 'trainDraws', 'hidden', 'epochs']);
const val = (c, k, d) => (c.params && c.params[k] !== undefined ? c.params[k] : d);

// ---------- Prawdopodobieństwa włączenia ----------
export function normalize(weights, k) {
  const n = weights.length;
  const w = weights.map((x) => (Number.isFinite(x) ? Math.max(x, 1e-12) : 1e-12));
  const p = new Array(n).fill(0);
  const capped = new Set();
  for (let it = 0; it < n; it++) {
    const free = [];
    for (let i = 0; i < n; i++) if (!capped.has(i)) free.push(i);
    const remaining = k - capped.size;
    let total = 0; for (const i of free) total += w[i];
    let newly = false;
    for (const i of free) {
      p[i] = total > 0 ? remaining * w[i] / total : remaining / free.length;
      if (p[i] >= 1) { p[i] = 1; capped.add(i); newly = true; }
    }
    if (!newly) break;
  }
  for (const i of capped) p[i] = 1;
  return p;
}
export const shrink = (p, k, lambda) => { const u = k / p.length; return p.map((x) => lambda * x + (1 - lambda) * u); };
export const uniformDist = (r = CURRENT) => ({ main: new Array(r.mainMax).fill(r.mainCount / r.mainMax), euro: new Array(r.euroMax).fill(r.euroCount / r.euroMax), ruleSetId: r.id });
export function brierMain(dist, draw) {
  const hit = new Set(draw.main); let s = 0;
  for (let i = 0; i < dist.main.length; i++) { const y = hit.has(i + 1) ? 1 : 0; s += (dist.main[i] - y) ** 2; }
  return s / dist.main.length;
}

function weighted(sets, poolSize, picks, maxAge, alpha, lambda, weight) {
  const c = new Array(poolSize).fill(0); let tw = 0;
  const n = sets.length, limit = maxAge == null ? n : Math.min(maxAge, n);
  for (let age = 0; age < limit; age++) {
    const w = weight(age); tw += w;
    for (const x of sets[n - 1 - age]) if (x >= 1 && x <= poolSize) c[x - 1] += w;
  }
  const p0 = picks / poolSize;
  return shrink(normalize(c.map((v) => (v + alpha * p0) / (tw + alpha)), picks), picks, lambda);
}
const era = (h, r) => h.filter((d) => d.ruleSetId === r.id);

export function bayesPosterior(sets, poolSize, picks, minStrength) {
  const n = sets.length, p0 = picks / poolSize;
  if (n === 0) return { probs: new Array(poolSize).fill(p0), strength: Infinity };
  const c = new Array(poolSize).fill(0);
  for (const s of sets) for (const x of s) if (x >= 1 && x <= poolSize) c[x - 1]++;
  const rates = c.map((v) => v / n), m = rates.reduce((a, b) => a + b, 0) / poolSize;
  const obsVar = rates.reduce((a, r) => a + (r - m) ** 2, 0) / (poolSize - 1);
  const excess = obsVar - p0 * (1 - p0) / n;
  const strength = excess > 0 ? Math.max(minStrength, p0 * (1 - p0) / excess - 1) : Infinity;
  if (!Number.isFinite(strength)) return { probs: new Array(poolSize).fill(p0), strength };
  const a = strength * p0, b = strength * (1 - p0);
  return { probs: normalize(c.map((v) => (v + a) / (n + a + b)), picks), strength };
}

function markov(sets, poolSize, picks, alpha, lambda) {
  const p0 = picks / poolSize;
  if (sets.length < 2) return new Array(poolSize).fill(p0);
  const cnt = Array.from({ length: poolSize }, () => new Float64Array(poolSize)), rows = new Float64Array(poolSize);
  for (let t = 1; t < sets.length; t++) for (const j of sets[t - 1]) {
    if (j < 1 || j > poolSize) continue;
    rows[j - 1]++;
    for (const i of sets[t]) if (i >= 1 && i <= poolSize) cnt[j - 1][i - 1]++;
  }
  const score = new Array(poolSize).fill(0);
  for (const j of sets[sets.length - 1]) {
    if (j < 1 || j > poolSize) continue;
    for (let i = 0; i < poolSize; i++) score[i] += (cnt[j - 1][i] + alpha * p0) / (rows[j - 1] + alpha);
  }
  return shrink(normalize(score, picks), picks, lambda);
}

// ---------- Cechy ML (bez wycieku: cechy dla t korzystają tylko z losowań < t) ----------
export const FEATURE_NAMES = ['rate10', 'rate25', 'rate50', 'rate100', 'rateAll', 'gap', 'inLast', 'inLast2', 'position', 'even'];
export class FeatureBuilder {
  constructor(sets, poolSize, picks) {
    this.sets = sets; this.poolSize = poolSize; this.p0 = picks / poolSize;
    const n = sets.length, W = poolSize + 1;
    this.prefix = new Int32Array((n + 1) * W); this.last = new Int32Array((n + 1) * W).fill(-1);
    for (let t = 0; t < n; t++) {
      this.prefix.copyWithin((t + 1) * W, t * W, (t + 1) * W);
      this.last.copyWithin((t + 1) * W, t * W, (t + 1) * W);
      for (const x of sets[t]) if (x >= 1 && x <= poolSize) { this.prefix[(t + 1) * W + x]++; this.last[(t + 1) * W + x] = t; }
    }
    this.W = W;
  }
  rate(x, t, window) {
    const start = Math.max(0, t - window), len = t - start;
    if (len <= 0) return 1;
    return (this.prefix[t * this.W + x] - this.prefix[start * this.W + x]) / len / this.p0;
  }
  features(x, t) {
    const last = this.last[t * this.W + x];
    const gap = last < 0 ? t : t - 1 - last;
    return [this.rate(x, t, 10), this.rate(x, t, 25), this.rate(x, t, 50), this.rate(x, t, 100), this.rate(x, t, t),
      Math.min(5, gap * this.p0), t >= 1 && this.sets[t - 1].includes(x) ? 1 : 0, t >= 2 && this.sets[t - 2].includes(x) ? 1 : 0,
      x / this.poolSize, x % 2 === 0 ? 1 : 0];
  }
  trainingSet(from, to) {
    const xs = [], ys = [], lo = Math.max(1, from), hi = Math.min(to, this.sets.length);
    for (let t = lo; t < hi; t++) for (let x = 1; x <= this.poolSize; x++) { xs.push(this.features(x, t)); ys.push(this.sets[t].includes(x) ? 1 : 0); }
    return { xs, ys };
  }
}

const sigmoid = (z) => 1 / (1 + Math.exp(-Math.max(-30, Math.min(30, z))));

function logisticFitPredict({ xs, ys }, query, lr, l2) {
  const d = xs[0].length; const w = new Float64Array(d); let b = 0;
  for (let i = 0; i < xs.length; i++) { // jedno przejście SGD w kolejności chronologicznej (uczenie przyrostowe)
    const x = xs[i]; let z = b; for (let j = 0; j < d; j++) z += w[j] * x[j];
    const g = sigmoid(z) - ys[i];
    for (let j = 0; j < d; j++) w[j] -= lr * (g * x[j] + l2 * w[j]);
    b -= lr * g;
  }
  return query.map((x) => { let z = b; for (let j = 0; j < d; j++) z += w[j] * x[j]; return sigmoid(z); });
}

function mlpFitPredict({ xs, ys }, query, hidden, lr, epochs, seed) {
  const rng = new Rng(seed), d = xs[0].length;
  const W1 = Array.from({ length: hidden }, () => Array.from({ length: d }, () => (rng.next() * 2 - 1) * Math.sqrt(1 / d)));
  const b1 = new Float64Array(hidden), W2 = Array.from({ length: hidden }, () => (rng.next() * 2 - 1) * Math.sqrt(1 / hidden));
  let b2 = 0;
  const h = new Float64Array(hidden);
  const fwd = (x) => { let z = b2; for (let k = 0; k < hidden; k++) { let a = b1[k]; for (let j = 0; j < d; j++) a += W1[k][j] * x[j]; h[k] = a > 0 ? a : 0; z += W2[k] * h[k]; } return sigmoid(z); };
  const order = xs.map((_, i) => i);
  for (let e = 0; e < epochs; e++) {
    for (let i = order.length - 1; i > 0; i--) { const j = rng.int(0, i); [order[i], order[j]] = [order[j], order[i]]; }
    for (const i of order) {
      const x = xs[i], g = fwd(x) - ys[i];
      for (let k = 0; k < hidden; k++) {
        const gh = h[k] > 0 ? g * W2[k] : 0;
        W2[k] -= lr * g * h[k];
        if (gh !== 0) { for (let j = 0; j < d; j++) W1[k][j] -= lr * gh * x[j]; b1[k] -= lr * gh; }
      }
      b2 -= lr * g;
    }
  }
  return query.map(fwd);
}

function forestFitPredict({ xs, ys }, query, trees, maxDepth, minLeaf, seed) {
  const rng = new Rng(seed), d = xs[0].length, mtry = Math.max(1, Math.round(Math.sqrt(d)));
  const build = (idx, depth) => {
    let pos = 0; for (const i of idx) pos += ys[i];
    const pr = (pos + 1) / (idx.length + 2);
    if (depth >= maxDepth || idx.length < 2 * minLeaf || pos === 0 || pos === idx.length) return { leaf: pr };
    let best = null;
    const feats = new Set(); while (feats.size < mtry) feats.add(rng.int(0, d - 1));
    for (const f of feats) {
      const sorted = [...idx].sort((a, b) => xs[a][f] - xs[b][f]);
      let lp = 0, ln = 0; const tot = idx.length;
      for (let s = 0; s < tot - 1; s++) {
        lp += ys[sorted[s]]; ln++;
        if (ln < minLeaf || tot - ln < minLeaf) continue;
        const a = xs[sorted[s]][f], b = xs[sorted[s + 1]][f];
        if (a === b) continue;
        const rp = pos - lp, rn = tot - ln;
        const gini = ln * (1 - (lp / ln) ** 2 - (1 - lp / ln) ** 2) + rn * (1 - (rp / rn) ** 2 - (1 - rp / rn) ** 2);
        if (!best || gini < best.gini) best = { gini, f, thr: (a + b) / 2 };
      }
    }
    if (!best) return { leaf: pr };
    const L = [], R = [];
    for (const i of idx) (xs[i][best.f] <= best.thr ? L : R).push(i);
    return { f: best.f, thr: best.thr, l: build(L, depth + 1), r: build(R, depth + 1) };
  };
  const forest = [];
  for (let t = 0; t < trees; t++) {
    const boot = Array.from({ length: xs.length }, () => rng.int(0, xs.length - 1));
    forest.push(build(boot, 0));
  }
  const predict = (x) => { let s = 0; for (const tr of forest) { let n = tr; while (n.leaf === undefined) n = x[n.f] <= n.thr ? n.l : n.r; s += n.leaf; } return s / forest.length; };
  return query.map(predict);
}

function mlPipeline(sets, poolSize, picks, trainDraws, lambda, learner) {
  const uni = new Array(poolSize).fill(picks / poolSize);
  if (sets.length < 30) return uni;
  const fb = new FeatureBuilder(sets, poolSize, picks), n = sets.length;
  const train = fb.trainingSet(Math.max(10, n - trainDraws), n);
  if (!train.ys.length) return uni;
  const query = Array.from({ length: poolSize }, (_, i) => fb.features(i + 1, n));
  return shrink(normalize(learner(train, query), picks), picks, lambda);
}

// ---------- Fabryka ----------
export function makeModel(c) {
  const f = c.family;
  const both = (fnMain, fnEuro) => (history, r) => ({ main: fnMain(history, r), euro: fnEuro(history, r), ruleSetId: r.id });
  let dist;
  switch (f) {
    case 'uniform': dist = (_h, r) => uniformDist(r); break;
    case 'frequency': {
      const w = val(c, 'window', 0), a = val(c, 'alpha', 20), s = val(c, 'shrink', 1), age = w > 0 ? w : null;
      dist = both((h, r) => weighted(h.map((d) => d.main), r.mainMax, r.mainCount, age, a, s, () => 1),
        (h, r) => weighted(era(h, r).map((d) => d.euro), r.euroMax, r.euroCount, age, a, s, () => 1)); break;
    }
    case 'wma': {
      const w = Math.max(2, Math.round(val(c, 'window', 50))), a = val(c, 'alpha', 10), s = val(c, 'shrink', 1), wf = (age) => w - age;
      dist = both((h, r) => weighted(h.map((d) => d.main), r.mainMax, r.mainCount, w, a, s, wf),
        (h, r) => weighted(era(h, r).map((d) => d.euro), r.euroMax, r.euroCount, w, a, s, wf)); break;
    }
    case 'ewma': {
      const hl = Math.max(1, val(c, 'halfLife', 30)), a = val(c, 'alpha', 10), s = val(c, 'shrink', 1);
      const decay = 0.5 ** (1 / hl), maxAge = Math.floor(hl * 12), wf = (age) => decay ** age;
      dist = both((h, r) => weighted(h.map((d) => d.main), r.mainMax, r.mainCount, maxAge, a, s, wf),
        (h, r) => weighted(era(h, r).map((d) => d.euro), r.euroMax, r.euroCount, maxAge, a, s, wf)); break;
    }
    case 'bayesian': {
      const ms = val(c, 'minStrength', 50), w = Math.round(val(c, 'window', 0));
      dist = (history, r) => { const h = w > 0 ? history.slice(-w) : history;
        return { main: bayesPosterior(h.map((d) => d.main), r.mainMax, r.mainCount, ms).probs, euro: bayesPosterior(era(h, r).map((d) => d.euro), r.euroMax, r.euroCount, ms).probs, ruleSetId: r.id }; };
      break;
    }
    case 'cooccurrence': {
      const a = val(c, 'alpha', 50), s = val(c, 'shrink', 1), w = Math.round(val(c, 'window', 0));
      dist = (history, r) => { const h = w > 0 ? history.slice(-w) : history;
        return { main: markov(h.map((d) => d.main), r.mainMax, r.mainCount, a, s), euro: markov(era(h, r).map((d) => d.euro), r.euroMax, r.euroCount, a, s), ruleSetId: r.id }; };
      break;
    }
    case 'randomForest': case 'onlineLogistic': case 'neuralNet': {
      const td = Math.round(val(c, 'trainDraws', f === 'onlineLogistic' ? 400 : 250)), s = val(c, 'shrink', 1);
      const learner = (n) => (train, query) => {
        if (f === 'randomForest') return forestFitPredict(train, query, Math.round(val(c, 'trees', 30)), Math.round(val(c, 'maxDepth', 5)), Math.round(val(c, 'minLeaf', 60)), (val(c, 'seed', 42) + n) >>> 0);
        if (f === 'onlineLogistic') return logisticFitPredict(train, query, val(c, 'learningRate', 0.02), val(c, 'l2', 0.001));
        return mlpFitPredict(train, query, Math.round(val(c, 'hidden', 12)), val(c, 'learningRate', 0.01), Math.round(val(c, 'epochs', 2)), (val(c, 'seed', 7) + n) >>> 0);
      };
      dist = (h, r) => {
        const e = era(h, r);
        return { main: mlPipeline(h.map((d) => d.main), r.mainMax, r.mainCount, td, s, learner(h.length)),
          euro: mlPipeline(e.map((d) => d.euro), r.euroMax, r.euroCount, td, s, learner(e.length)), ruleSetId: r.id };
      };
      break;
    }
    case 'ensemble': {
      const members = (c.members && c.members.length ? c.members : DEFAULTS.ensemble.members).map(makeModel);
      let ws = members.map((_, i) => val(c, `w${i}`, 1));
      const tw = ws.reduce((a, b) => a + b, 0);
      ws = tw > 0 ? ws.map((x) => x / tw) : ws.map(() => 1 / members.length);
      dist = (h, r) => {
        const m = new Array(r.mainMax).fill(0), e = new Array(r.euroMax).fill(0);
        members.forEach((md, i) => { const d = md.distribution(h, r); d.main.forEach((v, k) => { m[k] += ws[i] * v; }); d.euro.forEach((v, k) => { e[k] += ws[i] * v; }); });
        return { main: m, euro: e, ruleSetId: r.id };
      };
      break;
    }
    default: throw new Error('Nieznana rodzina modelu: ' + f);
  }
  return { config: c, family: f, fingerprint: fingerprint(c), distribution: dist };
}

/** Zestawy losowane proporcjonalnie do prawdopodobieństw włączenia (bez powtórzeń zestawów). */
export function ticketsFrom(dist, count, rng, opts = {}) {
  const { excludedMain = new Set(), lockedMain = new Set(), excludedEuro = new Set(), lockedEuro = new Set() } = opts;
  const out = [], seen = new Set();
  let attempts = 0;
  while (out.length < count && attempts < count * 50) {
    attempts++;
    const m = weightedSubset(5, dist.main, rng, excludedMain, lockedMain);
    const e = weightedSubset(2, dist.euro, rng, excludedEuro, lockedEuro);
    if (!m || !e) break;
    const key = m.join('-') + '|' + e.join('-');
    if (!seen.has(key)) { seen.add(key); out.push({ main: m, euro: e }); }
  }
  return out;
}

export const seedFor = (fp, base) => (hashString(fp) ^ (base >>> 0)) >>> 0;
export { Rng };

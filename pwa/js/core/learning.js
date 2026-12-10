// Silnik samouczący się – port EJCore/Learning: rejestr wersji modeli, optymalizacja hiperparametrów
// (algorytm genetyczny / losowe przeszukiwanie), Research Agent, champion–challenger z rollbackiem,
// prognozy prospektywne zapisywane przed losowaniem. Uczciwość: promocja wymaga istotnej (Holm) przewagi
// PROSPEKTYWNEJ na ≥ 20 losowaniach; bez niej domyślny pozostaje generator losowy.
import { mean, sd, pairedOneSidedP, holm, benjaminiHochberg, twoSidedNormalP } from './math.js';
import { rulesFor, rulesById, CURRENT, nextDrawDay } from './rules.js';
import { defaultConfigs, makeModel, fingerprint, FAMILIES, HEAVY, SEARCH_SPACE, INTEGER_PARAMS, ticketsFrom } from './models.js';
import { evaluate, compare } from './backtest.js';
import { appendPrediction, verifyChain, evaluatePrediction } from './ledger.js';
import { randomnessTests, frequencyMain, frequencyEuro, structure, cooccurrence, ljungBox } from './stats.js';
import { Rng } from './rng.js';

export const SCHEMA = 1;

// ---------- Rejestr wersji ----------
export function newState(now = new Date()) {
  const s = { schema: SCHEMA, versions: [], ledger: [], evaluations: [], experiments: [], cycles: [], log: [], lastBacktest: null, skillHistory: [], anomalies: [], lastDeep: null };
  for (const c of defaultConfigs()) register(s, c, null, 'domyślna konfiguracja', c.family === 'uniform' ? 'champion' : 'active', now);
  return s;
}
export function register(s, config, parentId, origin, status, now = new Date()) {
  const fp = fingerprint(config);
  const ex = s.versions.find((v) => v.fingerprint === fp);
  if (ex) return ex;
  const next = Math.max(0, ...s.versions.filter((v) => v.family === config.family).map((v) => v.version)) + 1;
  const v = { id: `${config.family}-v${next}`, family: config.family, version: next, config, fingerprint: fp, createdAt: now.toISOString(), parentId, origin, status, enabled: true, validation: null, statusChangedAt: now.toISOString() };
  s.versions.push(v);
  return v;
}
export const champion = (s) => s.versions.find((v) => v.status === 'champion') || s.versions.find((v) => v.family === 'uniform');
export const evaluable = (s) => s.versions.filter((v) => v.enabled && v.status !== 'retired');
export function setStatus(s, id, status, now = new Date()) {
  const v = s.versions.find((x) => x.id === id);
  if (!v) return;
  if (status === 'champion') s.versions.forEach((x) => { if (x.status === 'champion') { x.status = 'active'; x.statusChangedAt = now.toISOString(); } });
  v.status = status; v.statusChangedAt = now.toISOString();
}
export function setEnabled(s, id, enabled) {
  const v = s.versions.find((x) => x.id === id);
  if (!v || (v.family === 'uniform' && !enabled)) return; // model referencyjny zawsze aktywny
  v.enabled = enabled;
}

// ---------- Podział chronologiczny i optymalizacja ----------
export function chronoSplit(n, minHistory = 100, holdoutFraction = 0.25, validationDraws = 150) {
  const hLen = Math.max(20, Math.floor(Math.max(0, n - minHistory) * holdoutFraction));
  const hStart = Math.max(minHistory, n - hLen), vStart = Math.max(minHistory, hStart - validationDraws);
  return { validation: [vStart, hStart], holdout: [hStart, n] };
}
function randomConfig(family, base, rng) {
  const p = { ...base.params };
  for (const [k, [lo, hi]] of Object.entries(SEARCH_SPACE[family])) { let v = lo + rng.next() * (hi - lo); if (INTEGER_PARAMS.has(k)) v = Math.round(v); p[k] = v; }
  return { family, params: p, members: base.members || [] };
}
function mutate(c, rate, rng) {
  const p = { ...c.params };
  for (const [k, [lo, hi]] of Object.entries(SEARCH_SPACE[c.family])) {
    if (rng.next() >= rate) continue;
    let v = (p[k] ?? lo) + (rng.next() * 0.4 - 0.2) * (hi - lo);
    v = Math.min(hi, Math.max(lo, v)); if (INTEGER_PARAMS.has(k)) v = Math.round(v); p[k] = v;
  }
  return { ...c, params: p };
}
function crossover(a, b, rng) { const p = { ...a.params }; for (const [k, v] of Object.entries(b.params)) if (rng.bool()) p[k] = v; return { ...a, params: p }; }
function score(c, draws, range, tickets, refit) {
  const r = evaluate(makeModel(c), draws, { range, ticketsPerDraw: tickets, randomRepetitions: 0, minHistory: 30, refitEvery: refit, seed: 99 });
  return { config: c, fingerprint: fingerprint(c), validationSkill: r.brierSkill, validationP: r.brierP };
}

export function optimize({ family, base, draws, split, method, budget, seed, refitEvery = 5, isCancelled = () => false }) {
  const rng = new Rng(seed), evaluated = [];
  const empty = { family, method, evaluated, best: null, holdoutSkill: null, holdoutP: null, holdoutDraws: 0, overfitGap: null, overfit: false };
  if (!Object.keys(SEARCH_SPACE[family]).length || budget <= 0 || split.validation[1] <= split.validation[0]) return empty;
  if (method === 'randomSearch') {
    evaluated.push(score(base, draws, split.validation, 2, refitEvery));
    for (let i = 1; i < budget && !isCancelled(); i++) evaluated.push(score(randomConfig(family, base, rng), draws, split.validation, 2, refitEvery));
  } else {
    const pop = Math.max(4, Math.min(8, Math.floor(budget / 3)));
    let population = [base, ...Array.from({ length: pop - 1 }, () => randomConfig(family, base, rng))];
    let used = 0;
    while (used < budget && !isCancelled()) {
      const scored = population.map((c) => { used++; return score(c, draws, split.validation, 2, refitEvery); });
      evaluated.push(...scored);
      const elite = scored.sort((a, b) => b.validationSkill - a.validationSkill).slice(0, Math.max(2, pop / 2)).map((x) => x.config);
      const next = [...elite];
      while (next.length < pop) next.push(mutate(crossover(rng.pick(elite), rng.pick(elite), rng), 0.5, rng));
      population = next;
    }
  }
  const best = evaluated.reduce((a, b) => (!a || b.validationSkill > a.validationSkill ? b : a), null);
  if (!best) return empty;
  const h = evaluate(makeModel(best.config), draws, { range: split.holdout, ticketsPerDraw: 10, randomRepetitions: 100, minHistory: 30, refitEvery, seed: 4242 });
  const gap = best.validationSkill - h.brierSkill;
  const overfit = best.validationSkill > 0 && (h.brierSkill <= 0 || gap > Math.abs(best.validationSkill) * 0.5);
  return { family, method, evaluated, best, holdoutSkill: h.brierSkill, holdoutP: h.brierP, holdoutDraws: h.testedDraws, overfitGap: gap, overfit };
}

// ---------- Research Agent ----------
function selectionTest(draws, setSize, minHistory, select) {
  if (draws.length <= minHistory + 10) return [0, 1, 'za mało danych'];
  const hits = [];
  for (let t = minHistory; t < draws.length; t++) { const s = select(draws.slice(0, t)); hits.push(draws[t].main.filter((x) => s.has(x)).length); }
  const expected = 5 * setSize / 50, variance = 5 * (setSize / 50) * (1 - setSize / 50) * 45 / 49, m = mean(hits);
  const z = (m - expected) / Math.sqrt(variance / hits.length);
  return [z, twoSidedNormalP(z), `średnio ${m.toFixed(3)} trafień vs ${expected.toFixed(3)} oczekiwanych`];
}
function topByCount(h, window, k, ascending) {
  const c = new Array(51).fill(0);
  h.slice(-window).forEach((d) => d.main.forEach((x) => c[x]++));
  const order = Array.from({ length: 50 }, (_, i) => i + 1).sort((a, b) => (ascending ? c[a] - c[b] || a - b : c[b] - c[a] || a - b));
  return new Set(order.slice(0, k));
}
function overdue(h, k) {
  const last = new Array(51).fill(-1);
  h.forEach((d, i) => d.main.forEach((x) => { last[x] = i; }));
  return new Set(Array.from({ length: 50 }, (_, i) => i + 1).sort((a, b) => last[a] - last[b] || a - b).slice(0, k));
}
export function hypotheses() {
  const hs = [
    { id: 'H-freq-main', title: 'Liczby główne mają nierówne prawdopodobieństwa', params: 'full', test: (d) => { const f = frequencyMain(d); return [f.chiSquare, f.pValue, `χ²=${f.chiSquare.toFixed(1)}`]; }, proposal: 'Rozważ challengera Bayesian/Frequency z dłuższym oknem.' },
    { id: 'H-freq-euro', title: 'Liczby dodatkowe (bieżący okres) mają nierówne prawdopodobieństwa', params: CURRENT.id, test: (d) => { const f = frequencyEuro(d); return [f.chiSquare, f.pValue, `χ²=${f.chiSquare.toFixed(1)}, n=${f.drawCount}`]; }, proposal: 'Rozważ challengera Bayesian dla liczb dodatkowych.' },
  ];
  for (const w of [10, 25, 50, 100]) {
    hs.push({ id: `H-hot-${w}`, title: `„Gorące” liczby (top 10 z ostatnich ${w}) trafiają częściej`, params: `w=${w}`, test: (d) => selectionTest(d, 10, Math.max(w, 50), (h) => topByCount(h, w, 10, false)), proposal: `Rozważ challengera EWMA z półokresem ≈ ${w / 2}.` });
    hs.push({ id: `H-cold-${w}`, title: `„Zimne” liczby (bottom 10 z ostatnich ${w}) trafiają częściej`, params: `w=${w}`, test: (d) => selectionTest(d, 10, Math.max(w, 50), (h) => topByCount(h, w, 10, true)), proposal: 'Hipoteza „powrotu do średniej” – rozważ challengera z ujemnym ważeniem częstości.' });
  }
  hs.push({ id: 'H-overdue', title: 'Liczby najdłużej niewylosowane trafiają częściej (błąd hazardzisty)', params: 'k=10', test: (d) => selectionTest(d, 10, 50, (h) => overdue(h, 10)), proposal: 'Brak uzasadnienia teoretycznego – wynik pozytywny traktuj jako fałszywy alarm do czasu replikacji.' });
  hs.push({ id: 'H-repeat', title: 'Liczby z poprzedniego losowania powtarzają się częściej niż losowo', params: 'lag=1', test: (d) => selectionTest(d, 5, 10, (h) => new Set(h[h.length - 1]?.main || [])), proposal: 'Rozważ challengera Co-occurrence/Markov.' });
  hs.push({ id: 'H-sum-acf', title: 'Sumy kolejnych losowań są autokorelowane', params: 'lag1-10', test: (d) => { const r = ljungBox(d.map((x) => x.main.reduce((a, b) => a + b, 0)), 10); return [r.q, r.p, `Q=${r.q.toFixed(1)}`]; }, proposal: 'Rozważ filtr sumy w strategii własnej.' });
  hs.push({ id: 'H-parity', title: 'Rozkład parzystych/nieparzystych odbiega od hipergeometrycznego', params: '', test: (d) => { const c = structure(d).evenOdd; return [c.chiSquare, c.pValue, `χ²=${c.chiSquare.toFixed(1)}`]; }, proposal: 'Rozważ filtr parzystości w strategii własnej.' });
  hs.push({ id: 'H-pairs', title: 'Pary liczb współwystępują częściej niż losowo (FDR)', params: '', test: (d) => { const r = cooccurrence(d); const minQ = Math.min(1, ...r.topPairs.map((p) => p.q)); return [r.significantPairs, minQ, `${r.significantPairs} istotnych par po FDR`]; }, proposal: 'Rozważ challengera Co-occurrence z silniejszym wygładzaniem.' });
  return hs;
}
function shouldRun(experiments, hid, fp, n) {
  const past = experiments.filter((e) => e.hypothesisId === hid);
  if (past.some((e) => e.fingerprint === fp)) return false;
  if (!past.length) return true;
  let rej = 0; for (let i = past.length - 1; i >= 0 && past[i].status === 'rejected'; i--) rej++;
  const required = rej >= 3 ? 50 : rej >= 1 ? 10 : 1;
  return n - past[past.length - 1].drawCount >= required;
}
export function runResearch(draws, experiments, now = new Date()) {
  const cat = hypotheses(), exps = [];
  let skipped = 0;
  for (const h of cat) {
    const fp = `${h.id}|${h.params}|n=${draws.length}`;
    if (!shouldRun(experiments, h.id, fp, draws.length)) { skipped++; continue; }
    const [stat, p, effect] = h.test(draws);
    const rep = draws.length >= 200 ? h.test(draws.slice(Math.floor(draws.length / 2)))[1] : null;
    exps.push({ id: `${h.id}@${draws.length}`, hypothesisId: h.id, fingerprint: fp, title: h.title, date: now.toISOString(), drawCount: draws.length, statistic: stat, p, q: 1, replicationP: rep, status: 'rejected', effect, proposal: null });
  }
  const q = benjaminiHochberg(exps.map((e) => e.p));
  const log = [];
  exps.forEach((e, i) => {
    e.q = q[i];
    if (q[i] < 0.05) {
      if (e.replicationP !== null && e.replicationP < 0.05) { e.status = 'confirmed'; e.proposal = cat.find((h) => h.id === e.hypothesisId).proposal; }
      else e.status = 'inconclusive';
    }
    log.push(entry('experiment', `${e.title}: ${{ confirmed: 'potwierdzona', rejected: 'odrzucona', inconclusive: 'niepotwierdzona' }[e.status]} (p=${e.p.toFixed(4)}, q=${e.q.toFixed(4)}; ${e.effect})`, now));
  });
  if (!exps.length) log.push(entry('info', 'Research Agent: brak nowych hipotez do testowania (wszystkie sprawdzone na obecnych danych).', now));
  return { experiments: exps, skipped, log };
}

const entry = (kind, message, now) => ({ date: now.toISOString(), kind, message });

// ---------- Statystyki prospektywne (tylko z prognoz zapisanych przed losowaniem) ----------
export function prospectiveStats(evals) {
  const by = new Map();
  evals.forEach((e) => { if (!by.has(e.modelVersionId)) by.set(e.modelVersionId, []); by.get(e.modelVersionId).push(e); });
  const out = {};
  for (const [id, list] of by) {
    const diffs = list.map((e) => e.brier - e.brierUniform);
    const bM = mean(list.map((e) => e.brier)), bU = mean(list.map((e) => e.brierUniform));
    out[id] = { modelVersionId: id, evaluatedDraws: list.length, meanMainHits: mean(list.map((e) => e.meanMainHits)), brier: bM, brierUniform: bU,
      brierSkill: bU > 0 ? 1 - bM / bU : 0, p: list.length > 2 ? pairedOneSidedP(diffs) : 1, meanProbOfHits: mean(list.flatMap((e) => e.probOfHits || [])) };
  }
  return out;
}

export const DEFAULT_LEARNING = { optimizationBudget: 12, familiesPerCycle: 2, minProspectiveDraws: 20, alpha: 0.05, ticketsPerPrediction: 5, deep: false, includeHeavy: false };
export const DEEP_LEARNING = { ...DEFAULT_LEARNING, optimizationBudget: 30, familiesPerCycle: 8, deep: true, includeHeavy: true };
export const OPTIMIZABLE = ['frequency', 'wma', 'ewma', 'bayesian', 'cooccurrence', 'randomForest', 'onlineLogistic', 'neuralNet'];

/**
 * Pełny cykl uczenia (kroki 1–10). Funkcja zwraca NOWY stan (wejście nie jest modyfikowane).
 * @param {object} input stan
 * @param {Array} draws losowania posortowane chronologicznie
 */
export function runCycle(input, draws, { newDraws = 0, trigger = 'auto', config = DEFAULT_LEARNING, now = new Date(), progress = () => {}, isCancelled = () => false, writePredictions = true } = {}) {
  const s = structuredClone(input);
  const c = { ...DEFAULT_LEARNING, ...config };
  const started = new Date();
  const byDay = new Map(draws.map((d) => [d.date, d]));
  const log = [];
  const note = (k, m) => log.push(entry(k, m, now));
  note('data', `Cykl ${s.cycles.length + 1} (${trigger}): ${draws.length} losowań w bazie, ${newDraws} nowych.`);

  // 2–3. Porównanie zapisanych prognoz z wynikami
  progress('Ocena zapisanych prognoz', 0.05);
  const done = new Set(s.evaluations.map((e) => e.predictionId));
  let newEvals = 0;
  for (const r of s.ledger) {
    if (done.has(r.id)) continue;
    const d = byDay.get(r.targetDay);
    if (d) { const e = evaluatePrediction(r, d); if (e) { s.evaluations.push(e); newEvals++; } }
  }
  const chainErrors = verifyChain(s.ledger);
  if (chainErrors.length) note('warning', 'UWAGA: naruszenie integralności prognoz: ' + chainErrors.join('; '));
  else note('evaluation', `Oceniono ${newEvals} prognoz. Łańcuch prognoz zweryfikowany (${s.ledger.length} rekordów, brak modyfikacji).`);

  // 4. Analiza błędów (kalibracja prospektywna)
  const ps = prospectiveStats(s.evaluations);
  for (const st of Object.values(ps)) if (st.evaluatedDraws >= 5) {
    note('evaluation', `${st.modelVersionId}: ${st.evaluatedDraws} losowań prospektywnie, Brier skill ${(st.brierSkill * 100).toFixed(4)}%, p=${st.p.toFixed(3)}, śr. prawd. trafionych liczb ${st.meanProbOfHits.toFixed(4)} (losowy 0,1000).`);
  }

  // 5. Baza wiedzy: testy losowości + Research Agent
  progress('Testy losowości', 0.12);
  if (draws.length >= 30) { const rnd = randomnessTests(draws); s.anomalies = rnd.anomalies; note('info', rnd.conclusion); }
  progress('Research Agent – eksperymenty', 0.2);
  const ra = runResearch(draws, s.experiments, now);
  s.experiments.push(...ra.experiments);
  log.push(...ra.log);

  // 6–8. Optymalizacja i test na niezależnych danych
  const split = chronoSplit(draws.length);
  let challengers = 0;
  if (draws.length >= 200) {
    const pool = OPTIMIZABLE.filter((f) => c.includeHeavy || !HEAVY.has(f));
    const start = (s.cycles.length * c.familiesPerCycle) % pool.length;
    const fams = Array.from({ length: Math.min(c.familiesPerCycle, pool.length) }, (_, i) => pool[(start + i) % pool.length]);
    fams.forEach((fam, fi) => {
      if (isCancelled()) return;
      progress(`Optymalizacja: ${FAMILIES[fam].name}`, 0.25 + 0.45 * fi / fams.length);
      const baseV = s.versions.filter((v) => v.family === fam && v.status !== 'retired').sort((a, b) => b.version - a.version)[0];
      const base = baseV ? baseV.config : defaultConfigs().find((x) => x.family === fam);
      const method = (s.cycles.length + fi) % 2 === 0 ? 'genetic' : 'randomSearch';
      const heavy = HEAVY.has(fam);
      const res = optimize({ family: fam, base, draws, split, method, budget: heavy ? Math.max(3, Math.floor(c.optimizationBudget / 3)) : c.optimizationBudget, seed: draws.length * 31 + fi, refitEvery: heavy ? 10 : 3, isCancelled });
      if (!res.best) return;
      note('training', `${FAMILIES[fam].name}: ${method === 'genetic' ? 'algorytm genetyczny' : 'losowe przeszukiwanie'}, ${res.evaluated.length} konfiguracji; najlepsza walidacja skill ${(res.best.validationSkill * 100).toFixed(4)}%, test niezależny ${res.holdoutSkill === null ? '–' : (res.holdoutSkill * 100).toFixed(4) + '% (p=' + res.holdoutP.toFixed(3) + ')'}.`);
      if (res.overfit) { note('rejection', `${FAMILIES[fam].name}: wykryto przeuczenie (luka walidacja–test ${res.overfitGap.toFixed(5)}) – konfiguracja odrzucona.`); return; }
      if (res.best.fingerprint !== fingerprint(base) && res.holdoutSkill > 0) {
        const parent = s.versions.find((v) => v.fingerprint === fingerprint(base));
        const v = register(s, res.best.config, parent?.id || null, `optymalizacja ${method}, cykl ${s.cycles.length + 1}`, 'challenger', now);
        v.validation = { validationSkill: res.best.validationSkill, holdoutSkill: res.holdoutSkill, holdoutP: res.holdoutP, holdoutDraws: res.holdoutDraws, overfitGap: res.overfitGap, evaluatedAt: now.toISOString() };
        challengers++;
        note('training', `Nowy challenger ${v.id} (${v.fingerprint}). Wymaga ${c.minProspectiveDraws} losowań oceny prospektywnej przed ewentualną promocją.`);
      } else note('rejection', `${FAMILIES[fam].name}: brak konfiguracji lepszej od losowej na zbiorze testowym – bez zmian.`);
    });
  } else note('info', `Za mało danych (${draws.length} < 200) na optymalizację z niezależnym zbiorem testowym.`);

  // 9. Champion–Challenger + rollback
  progress('Champion–Challenger', 0.72);
  let promotions = 0, rollbacks = 0;
  const champ = champion(s);
  const eligible = s.versions.filter((v) => v.status === 'challenger' && v.enabled && ps[v.id] && ps[v.id].evaluatedDraws >= c.minProspectiveDraws);
  if (eligible.length) {
    const adj = holm(eligible.map((v) => ps[v.id].p));
    const champSkill = ps[champ.id]?.brierSkill ?? 0;
    const winners = eligible.map((v, i) => i).filter((i) => adj[i] < c.alpha && ps[eligible[i].id].brierSkill > champSkill).sort((a, b) => ps[eligible[b].id].brierSkill - ps[eligible[a].id].brierSkill);
    eligible.forEach((v, i) => {
      if (!winners.includes(i) && ps[v.id].brierSkill <= 0) { setStatus(s, v.id, 'retired', now); note('rejection', `Challenger ${v.id} wycofany: brak przewagi prospektywnej (skill ${(ps[v.id].brierSkill * 100).toFixed(4)}%, p Holma ${adj[i].toFixed(3)}).`); }
    });
    if (winners.length) { const w = eligible[winners[0]]; setStatus(s, w.id, 'champion', now); promotions++; note('promotion', `PROMOCJA: ${w.id} zastępuje ${champ.id} – istotna przewaga prospektywna (p Holma ${adj[winners[0]].toFixed(4)}).`); }
  }
  const cur = champion(s);
  if (cur.family !== 'uniform' && ps[cur.id] && ps[cur.id].evaluatedDraws >= c.minProspectiveDraws && ps[cur.id].brierSkill < 0) {
    setStatus(s, cur.id, 'active', now);
    setStatus(s, s.versions.find((v) => v.family === 'uniform').id, 'champion', now);
    rollbacks++;
    note('rollback', `ROLLBACK: ${cur.id} pogorszył wyniki (skill ${(ps[cur.id].brierSkill * 100).toFixed(4)}%) – przywrócono generator losowy.`);
  }

  // Ranking poza zbiorem treningowym
  progress('Backtesting rankingowy', 0.78);
  if (draws.length >= 130) {
    const versions = evaluable(s).filter((v) => c.includeHeavy || !HEAVY.has(v.family));
    const rep = compare(versions.map((v) => v.config), draws, { range: split.holdout, ticketsPerDraw: 10, randomRepetitions: c.deep ? 300 : 100, minHistory: 100, refitEvery: c.deep ? 1 : 3, seed: draws.length }, c.alpha, null, isCancelled);
    rep.results.forEach((r) => { const v = versions.find((x) => x.fingerprint === r.fingerprint); if (v) { r.versionId = v.id; s.skillHistory.push({ date: now.toISOString(), modelVersionId: v.id, holdoutSkill: r.brierSkill, prospectiveSkill: ps[v.id]?.brierSkill ?? null }); } });
    if (s.skillHistory.length > 4000) s.skillHistory = s.skillHistory.slice(-4000);
    s.lastBacktest = { ...rep, results: rep.results.map(({ cumulative, ...rest }) => rest), ranking: undefined };
    note('evaluation', rep.verdict);
  }

  // 10. Prognozy na najbliższe losowanie (zapis przed losowaniem, łańcuch SHA-256)
  let created = 0;
  if (writePredictions) {
    progress('Prognozy na kolejne losowanie', 0.95);
    const target = nextDrawDay(now), rules = rulesFor(target) || CURRENT;
    const existing = new Set(s.ledger.filter((r) => r.targetDay === target).map((r) => r.modelVersionId));
    const rng = new Rng();
    for (const v of evaluable(s)) {
      if (existing.has(v.id)) continue;
      const m = makeModel(v.config), dist = m.distribution(draws, rules);
      try { s.ledger.push(appendPrediction(s.ledger, { targetDay: target, modelVersionId: v.id, config: v.config, fingerprint: v.fingerprint, tickets: ticketsFrom(dist, c.ticketsPerPrediction, rng), dist, origin: trigger, now })); created++; }
      catch (e) { note('warning', e.message); }
    }
    note('info', `Zapisano ${created} prognoz na losowanie ${target} (łańcuch SHA-256).`);
  }
  s.cycles.push({ number: s.cycles.length + 1, startedAt: started.toISOString(), finishedAt: new Date().toISOString(), drawCount: draws.length, newDraws, evaluatedPredictions: newEvals,
    experimentsRun: ra.experiments.length, challengersCreated: challengers, promotions, rollbacks, championId: champion(s).id, trigger, deep: !!c.deep });
  s.log.push(...log);
  if (s.log.length > 5000) s.log = s.log.slice(-5000);
  progress('Gotowe', 1);
  return s;
}

/** Podsumowanie do „AI Learning Center”. */
export function learningSummary(s) {
  const ps = prospectiveStats(s.evaluations);
  const ch = champion(s);
  const bt = s.lastBacktest;
  const best = bt ? [...bt.results].sort((a, b) => b.brierSkill - a.brierSkill)[0] : null;
  return {
    cycles: s.cycles.length, lastTraining: s.cycles.at(-1)?.finishedAt || null, versions: s.versions.length, generation: ch.version,
    champion: ch, challengers: s.versions.filter((v) => v.status === 'challenger'), retired: s.versions.filter((v) => v.status === 'retired').length,
    predictions: s.ledger.length, evaluated: s.evaluations.length, experiments: s.experiments.length,
    confirmed: s.experiments.filter((e) => e.status === 'confirmed').length, rejected: s.experiments.filter((e) => e.status === 'rejected').length,
    prospective: ps, bestHoldout: best, anyEdge: bt ? bt.anyBeatsRandom : false, verdict: bt?.verdict || null,
    chainOk: verifyChain(s.ledger).length === 0,
  };
}
export { rulesById };

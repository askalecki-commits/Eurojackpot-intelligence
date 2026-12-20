import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import * as M from '../../js/core/math.js';
import { rulesFor, combinations, nextDrawDay, drawInstant, expectedDrawDays, tiers, anyPrizeProbability, tierOf } from '../../js/core/rules.js';
import { makeDraw, validateDraw, mergeDraws, missingDraws, toCSV, fromCSV, toJSON, fromJSON, parseLottoJson, fetchLottoHistory, migrateTemplate, DEFAULT_API, LEGACY_TEMPLATES, parseBayernArchive } from '../../js/core/data.js';
import { unzip } from '../../scripts/unzip.mjs';
import { frequencyMain, frequencyEuro, hotCold, cooccurrence, structure, randomnessTests, sumDistribution } from '../../js/core/stats.js';
import { makeModel, DEFAULTS, normalize, ticketsFrom, fingerprint, uniformDist } from '../../js/core/models.js';
import { evaluate, compare } from '../../js/core/backtest.js';
import { generate } from '../../js/core/generator.js';
import { simulate, summarize } from '../../js/core/montecarlo.js';
import { sha256Hex, appendPrediction, verifyChain, evaluatePrediction } from '../../js/core/ledger.js';
import { newState, runCycle, champion, learningSummary, chronoSplit, setEnabled } from '../../js/core/learning.js';
import { summarizeBudget } from '../../js/core/budget.js';
import { Rng, uniformSubset, weightedSubset } from '../../js/core/rng.js';
import { synthetic, biased } from './support.mjs';

const close = (a, b, tol, msg) => assert.ok(Math.abs(a - b) <= tol, `${msg ?? ''} ${a} vs ${b}`);

// ---------- zgodność z Pythonem/SciPy (golden) ----------
const golden = JSON.parse(fs.readFileSync(new URL('../fixtures/golden.json', import.meta.url)));
const fixture = JSON.parse(fs.readFileSync(new URL('../fixtures/synthetic_draws.json', import.meta.url))).map((d) => makeDraw(d));

test('golden: funkcje specjalne zgodne ze SciPy', () => {
  for (const [x, k, p] of golden.special.chi2_sf) close(M.chiSquareSF(x, k), p, 1e-9 + 1e-7 * p, 'chi2');
  for (const [t, df, p] of golden.special.t_two_sided) close(M.studentTTwoSidedP(t, df), p, 1e-9, 't');
  for (const [q, z] of golden.special.normal_quantile) close(M.normalQuantile(q), z, 2e-9 * Math.max(1, Math.abs(z)), 'norm');
  golden.special.holm.forEach((v, i) => close(M.holm(golden.special.holm_input)[i], v, 1e-12));
  golden.special.bh.forEach((v, i) => close(M.benjaminiHochberg(golden.special.holm_input)[i], v, 1e-12));
});
test('golden: częstości i chi² zgodne z Pythonem', () => {
  const f = frequencyMain(fixture);
  assert.deepEqual(f.numbers.map((x) => x.count), golden.frequency_main.counts.slice(0));
  close(f.chiSquare, golden.frequency_main.chi2_corrected, 1e-9);
  close(f.pValue, golden.frequency_main.p, 1e-9);
});
test('golden: modele statystyczne zgodne z Pythonem', () => {
  const r = rulesFor(fixture.at(-1).date);
  const cmp = (c, key) => makeModel(c).distribution(fixture, r).main.forEach((v, i) => close(v, golden.models_main[key][i], 1e-10, key));
  cmp(DEFAULTS.frequency, 'frequency_alpha20');
  cmp(DEFAULTS.ewma, 'ewma_hl30_alpha10');
  cmp(DEFAULTS.bayesian, 'bayesian_min50');
  cmp(DEFAULTS.cooccurrence, 'markov_alpha50');
});

// ---------- matematyka ----------
test('kombinatoryka i szanse wygranej', () => {
  assert.equal(combinations(rulesFor('2026-12-08')), 139838160);
  assert.equal(combinations(rulesFor('2020-01-03')), 95344200);
  assert.equal(combinations(rulesFor('2013-01-04')), 59325280);
  close(tiers().reduce((a, t) => a + t.probability, 0), anyPrizeProbability(), 1e-15);
  assert.equal(tierOf(5, 2), 1); assert.equal(tierOf(2, 1), 12); assert.equal(tierOf(1, 1), 0);
  close(sumDistribution().reduce((a, b) => a + b, 0), 1, 1e-12);
});
test('Wilson, kwantyle, poisson', () => {
  const w = M.wilson(10, 100); assert.ok(w.lower < 0.1 && w.upper > 0.1);
  close(M.quantile([1, 2, 3, 4], 0.5), 2.5, 1e-12);
  close(M.poissonTwoSided(0, 0.0001), 1, 1e-3);
});

// ---------- RNG ----------
test('RNG deterministyczny i bez obciążenia', () => {
  const a = new Rng(5), b = new Rng(5);
  for (let i = 0; i < 10; i++) assert.equal(a.next(), b.next());
  const rng = new Rng(1), c = new Array(51).fill(0);
  for (let i = 0; i < 20000; i++) uniformSubset(5, 50, rng).forEach((x) => c[x]++);
  const chi = c.slice(1).reduce((s, x) => s + (x - 2000) ** 2 / 2000, 0);
  assert.ok(M.chiSquareSF(chi * 49 / 45, 49) > 0.001);
  const ws = weightedSubset(5, new Array(50).fill(1), rng, new Set([1, 2]), new Set([3]));
  assert.ok(ws.includes(3) && !ws.includes(1) && !ws.includes(2) && ws.length === 5);
});

// ---------- dane ----------
test('walidacja losowań', () => {
  assert.deepEqual(validateDraw(makeDraw({ date: '2026-12-08', main: [1, 4, 17, 24, 47], euro: [7, 8] }), '2026-12-10'), []);
  assert.ok(validateDraw(makeDraw({ date: '2026-12-09', main: [1, 4, 17, 24, 47], euro: [7, 8] }), '2026-12-10').length); // środa
  assert.ok(validateDraw(makeDraw({ date: '2020-01-03', main: [1, 4, 17, 24, 47], euro: [11, 8] }), '2026-12-10').length); // euro 11 w okresie 2/10
  assert.ok(validateDraw(makeDraw({ date: '2026-12-08', main: [1, 1, 17, 24, 47], euro: [7, 8] }), '2026-12-10').length);
  assert.ok(validateDraw(makeDraw({ date: '2027-01-01', main: [1, 2, 17, 24, 47], euro: [7, 8] }), '2026-12-10').length);
});
test('scalanie: duplikaty, konflikty, uzupełnienia', () => {
  const a = makeDraw({ date: '2026-12-08', main: [1, 4, 17, 24, 47], euro: [7, 8] });
  const r = mergeDraws([a], [{ ...a, number: 728 }, makeDraw({ date: '2026-12-08', main: [2, 4, 17, 24, 47], euro: [7, 8] }), makeDraw({ date: '2026-12-04', main: [16, 22, 23, 42, 49], euro: [1, 5] })], '2026-12-10');
  assert.equal(r.inserted, 1); assert.equal(r.updated, 1); assert.equal(r.conflicts.length, 1); assert.equal(r.draws.length, 2);
  assert.equal(r.draws[1].number, 728);
});
test('braki w danych wg harmonogramu', () => {
  const d = synthetic(60, 9);
  const holes = d.filter((_, i) => i !== 20 && i !== 40);
  assert.deepEqual(missingDraws(holes), [d[20].date, d[40].date]);
  assert.deepEqual(expectedDrawDays('2022-03-21', '2022-03-31'), ['2022-03-25', '2022-03-29']); // wt 22 jeszcze wg starych zasad (tylko piątki)
});
test('CSV i JSON – podróż w obie strony', () => {
  const d = synthetic(30, 4);
  const back = fromCSV(toCSV(d));
  assert.deepEqual(back.map((x) => [x.date, x.main, x.euro]), d.map((x) => [x.date, x.main, x.euro]));
  assert.deepEqual(fromJSON(toJSON(d)).map((x) => x.main), d.map((x) => x.main));
  const simple = fromCSV('08.12.2026;1;4;17;24;47;7;8\n');
  assert.equal(simple[0].date, '2026-12-08'); assert.deepEqual(simple[0].euro, [7, 8]);
});
test('parser odpowiedzi API LOTTO', () => {
  const payload = { items: [{ drawSystemId: 728, drawDate: '2026-12-08T21:00:00Z', gameType: 'EuroJackpot', results: [{ resultsJson: [47, 1, 4, 17, 24], specialResults: [8, 7], gameType: 'EuroJackpot' }] },
    { drawSystemId: 9, drawDate: '2026-12-08', gameType: 'Lotto', results: [{ resultsJson: [1, 2, 3, 4, 5, 6], specialResults: [] }] }] };
  const d = parseLottoJson(payload);
  assert.equal(d.length, 1); assert.equal(d[0].number, 728); assert.deepEqual(d[0].main, [1, 4, 17, 24, 47]); assert.deepEqual(d[0].euro, [7, 8]);
});
// Atrapa API zgodna ze specyfikacją LOTTO OpenAPI v1.0 (tag „Wyniki”).
function mockLotto(draws, { pageLog = [] } = {}) {
  const sorted = [...draws].sort((a, b) => (a.date < b.date ? 1 : -1));
  const group = (d) => ({ drawSystemId: d.number, drawDate: d.date + 'T20:00:00Z', gameType: 'EuroJackpot', multiplierValue: null, showSpecialResults: true,
    isNewEuroJackpotDraw: d.date >= '2022-03-25',
    results: [{ drawDate: d.date + 'T20:00:00Z', drawSystemId: d.number, gameType: 'EuroJackpot', resultsJson: d.main, specialResults: d.euro }] });
  return async (url, opts) => {
    assert.equal(opts.headers.secret, 'KLUCZ'); assert.equal(opts.headers.Authorization, 'secret: KLUCZ');
    const u = new URL(url); pageLog.push(u.pathname + u.search);
    if (u.pathname.endsWith('/last-results-per-game')) {
      assert.equal(u.searchParams.get('gameType'), 'EuroJackpot');
      return { ok: true, status: 200, json: async () => [group(sorted[0])] };
    }
    assert.equal(u.pathname, '/api/open/v1/lotteries/draw-results/by-gametype');
    assert.equal(u.searchParams.get('game'), 'EuroJackpot'); assert.equal(u.searchParams.get('sort'), 'drawDate'); assert.equal(u.searchParams.get('order'), 'DESC');
    const index = +u.searchParams.get('index'), size = +u.searchParams.get('size');
    const items = sorted.slice((index - 1) * size, index * size).map(group);
    return { ok: true, status: 200, json: async () => ({ code: 200, message: null, showMorePossible: index * size < sorted.length, totalRows: sorted.length, items, meta: {} }) };
  };
}
test('API LOTTO: pełna historia stronami (by-gametype), oba nagłówki, schemat Pagination', async () => {
  const src = synthetic(250, 5).map((d, i) => ({ ...d, number: i + 1 }));
  const log = [];
  const got = await fetchLottoHistory({ apiKey: 'KLUCZ', fetchImpl: mockLotto(src, { pageLog: log }), pageSize: 100 });
  assert.equal(got.length, 250); assert.deepEqual(got.map((d) => d.date), src.map((d) => d.date).sort());
  assert.deepEqual(got.at(-1).main, [...src.at(-1).main].sort((a, b) => a - b));
  assert.equal(log.length, 3); // 3 strony po 100
});
test('API LOTTO: szybka aktualizacja last-results-per-game i dociąganie luki', async () => {
  const src = synthetic(60, 6).map((d, i) => ({ ...d, number: i + 1 }));
  let log = [];
  const one = await fetchLottoHistory({ apiKey: 'KLUCZ', stopAt: src.at(-2).date, fetchImpl: mockLotto(src, { pageLog: log }) });
  assert.deepEqual(one.map((d) => d.date), [src.at(-1).date]); assert.equal(log.length, 1); // tylko last-results
  log = [];
  assert.deepEqual(await fetchLottoHistory({ apiKey: 'KLUCZ', stopAt: src.at(-1).date, fetchImpl: mockLotto(src, { pageLog: log }) }), []);
  log = [];
  const gap = await fetchLottoHistory({ apiKey: 'KLUCZ', stopAt: src.at(-5).date, fetchImpl: mockLotto(src, { pageLog: log }), pageSize: 3 });
  assert.deepEqual(gap.map((d) => d.date), src.slice(-4).map((d) => d.date)); assert.ok(log.length >= 2);
  await assert.rejects(fetchLottoHistory({ apiKey: 'K', fetchImpl: async () => ({ ok: false, status: 401 }) }), /odrzucony klucz/);
  await assert.rejects(fetchLottoHistory({ apiKey: 'K', baseURL: 'http://developers.lotto.pl', fetchImpl: mockLotto(src) }), /HTTPS/);
  for (const t of LEGACY_TEMPLATES) assert.equal(migrateTemplate(t), DEFAULT_API.template);
  const bad = parseLottoJson([{ drawDate: '2021-01-08T20:00:00Z', gameType: 'EuroJackpot', isNewEuroJackpotDraw: true, results: [{ gameType: 'EuroJackpot', resultsJson: [1, 2, 3, 4, 5], specialResults: [1, 2] }] }]);
  assert.deepEqual(bad.eraMismatch, ['2021-01-08']);
});
test('archiwum LOTTO Bayern: ZIP → TXT → losowania z walidacją zasad', () => {
  const files = unzip(fs.readFileSync(new URL('../fixtures/bayern_sample.zip', import.meta.url)));
  const txt = files.find((f) => f.name.endsWith('.txt'));
  assert.ok(txt && files.length === 2);
  const draws = parseBayernArchive(txt.data.toString('latin1'));
  assert.deepEqual(draws.map((d) => d.date), ['2012-03-23', '2012-03-30', '2026-12-15', '2026-12-18']);
  assert.deepEqual(draws[0].main, [6, 11, 23, 31, 46]); assert.deepEqual(draws[0].euro, [1, 5]);
  assert.equal(draws[0].ruleSetId, 'EJ-2012'); assert.equal(draws.at(-1).ruleSetId, 'EJ-2022');
  assert.equal(draws.rejected.length, 2); // przed pierwszym losowaniem + sobota
});
test('harmonogram: najbliższe losowanie i strefa Helsinki', () => {
  assert.equal(nextDrawDay(new Date('2026-12-10T10:00:00Z')), '2026-12-11');
  assert.equal(nextDrawDay(new Date('2026-12-11T19:30:00Z')), '2026-12-15'); // 21:30 w Helsinkach – po losowaniu
  assert.equal(drawInstant('2026-12-11').toISOString(), '2026-12-11T19:00:00.000Z');
  assert.equal(drawInstant('2026-07-10').toISOString(), '2026-07-10T18:00:00.000Z'); // czas letni
});

// ---------- statystyka ----------
test('analizy statystyczne – spójność', () => {
  const d = synthetic(500, 11);
  const f = frequencyMain(d); assert.equal(f.numbers.reduce((a, x) => a + x.count, 0), 2500);
  const fe = frequencyEuro(d, rulesFor(d.at(-1).date)); assert.ok(fe.drawCount > 0 && fe.drawCount < 500);
  const hc = hotCold(d.map((x) => x.main), 50, 5, 25); assert.equal(hc.entries.length, 50); assert.ok(hc.note.includes('NIE'));
  const co = cooccurrence(d); assert.equal(co.matrix[1].reduce((a, b) => a + b, 0), f.numbers[0].count * 4);
  const st = structure(d); close(st.theoreticalMeanSum, 127.5, 0); assert.equal(st.all.length, 6);
  const rt = randomnessTests(d); assert.ok(rt.tests.length > 100); assert.ok(rt.tests.every((t) => t.holm >= t.p - 1e-12));
});

// ---------- modele ----------
test('modele: rozkłady sumują się do 5 i 2, brak wycieku', () => {
  const d = synthetic(320, 5), r = rulesFor(d.at(-1).date);
  for (const c of Object.values(DEFAULTS)) {
    const dist = makeModel(c).distribution(d, r);
    close(dist.main.reduce((a, b) => a + b, 0), 5, 1e-6, c.family); close(dist.euro.reduce((a, b) => a + b, 0), 2, 1e-6, c.family);
    assert.ok(dist.main.every((p) => p > 0 && p <= 1));
  }
  close(normalize([100, 1, 1, 1, 1, 1], 2)[0], 1, 1e-12);
  assert.equal(fingerprint(DEFAULTS.frequency), 'frequency(alpha=20,shrink=1,window=0)');
});
test('backtest: model widzi tylko przeszłość (spy)', () => {
  const d = synthetic(160, 6), seen = [];
  const spy = { family: 'uniform', fingerprint: 'spy', config: DEFAULTS.uniform, distribution: (h, r) => { seen.push(h.length); return uniformDist(r); } };
  evaluate(spy, d, { testDraws: 40, randomRepetitions: 5, minHistory: 100 });
  assert.deepEqual(seen, Array.from({ length: 40 }, (_, i) => 120 + i));
});
test('backtest: na uczciwych danych brak istotnej przewagi (Holm)', () => {
  const d = synthetic(420, 21);
  const rep = compare([DEFAULTS.uniform, DEFAULTS.frequency, DEFAULTS.ewma, DEFAULTS.bayesian, DEFAULTS.cooccurrence], d, { testDraws: 150, ticketsPerDraw: 5, randomRepetitions: 50, refitEvery: 3 });
  assert.equal(rep.anyBeatsRandom, false);
  assert.equal(rep.recommendedFamily, 'uniform');
  assert.ok(rep.verdict.includes('Żaden model'));
});
test('backtest: metoda wykrywa PRAWDZIWY sygnał (kontrola mocy)', () => {
  const d = biased(600, 3);
  const rep = compare([DEFAULTS.uniform, DEFAULTS.frequency], d, { testDraws: 300, ticketsPerDraw: 5, randomRepetitions: 50, refitEvery: 5 });
  const f = rep.results.find((x) => x.family === 'frequency');
  assert.ok(f.brierSkill > 0 && f.significant, `skill ${f.brierSkill} p ${f.holmP}`);
});

// ---------- generator ----------
test('generator: tryby, blokady, wykluczenia, unikalność, prawdopodobieństwo', () => {
  const d = synthetic(300, 8), rng = new Rng(3);
  for (const mode of ['random', 'statistical', 'aiEnsemble', 'historicalFrequency']) {
    const g = generate({ mode, count: 10 }, d, undefined, rng);
    assert.equal(new Set(g.map((x) => x.ticket.main.join() + x.ticket.euro.join())).size, 10);
    assert.ok(g.every((x) => x.jackpotProbability === 1 / 139838160));
  }
  const g = generate({ mode: 'random', count: 5, lockedMain: new Set([7]), excludedMain: new Set([1, 2, 3]), lockedEuro: new Set([12]) }, d, undefined, rng);
  assert.ok(g.every((x) => x.ticket.main.includes(7) && !x.ticket.main.some((n) => n <= 3) && x.ticket.euro.includes(12)));
  const c = generate({ mode: 'custom', count: 3, custom: { base: DEFAULTS.uniform, even: [2, 3], low: [2, 3], sum: [100, 150], allowConsecutive: false } }, d, undefined, rng);
  assert.ok(c.every((x) => { const e = x.ticket.main.filter((n) => n % 2 === 0).length; return e >= 2 && e <= 3; }));
  assert.throws(() => generate({ mode: 'random', count: 11 }, d));
  assert.throws(() => generate({ mode: 'random', count: 1, lockedMain: new Set([1, 2, 3, 4, 5, 6]) }, d));
});

// ---------- Monte Carlo ----------
test('Monte Carlo zgodne z teorią', () => {
  const acc = simulate(null, true, 100000, 1, 77);
  const s = summarize('random', acc);
  close(s.meanMainHits, 0.5, 0.01);
  assert.ok(s.pValue > 0.001);
  for (const t of s.tiers) { const e = t.probability * s.tickets; assert.ok(Math.abs(t.count - e) <= 4.5 * Math.sqrt(e) + 2, t.label); }
});

// ---------- rejestr prognoz ----------
test('SHA-256 – wektory testowe NIST', () => {
  assert.equal(sha256Hex(''), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
  assert.equal(sha256Hex('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  assert.equal(sha256Hex('a'.repeat(1000)), '41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3');
});
test('ledger: zapis przed losowaniem, wykrywanie modyfikacji, ocena', () => {
  const now = new Date('2026-12-10T10:00:00Z'), dist = uniformDist(rulesFor('2026-12-11'));
  let chain = [];
  chain.push(appendPrediction(chain, { targetDay: '2026-12-11', modelVersionId: 'uniform-v1', config: DEFAULTS.uniform, fingerprint: 'uniform()', tickets: [{ main: [1, 2, 3, 4, 5], euro: [1, 2] }], dist, now }));
  chain.push(appendPrediction(chain, { targetDay: '2026-12-11', modelVersionId: 'x-v1', config: DEFAULTS.frequency, fingerprint: 'f', tickets: [{ main: [1, 2, 3, 4, 6], euro: [1, 3] }], dist, now }));
  assert.deepEqual(verifyChain(chain), []);
  const roundtrip = JSON.parse(JSON.stringify(chain));
  assert.deepEqual(verifyChain(roundtrip), []);
  roundtrip[0].tickets[0].main[0] = 9;
  assert.ok(verifyChain(roundtrip).some((e) => e.includes('zmodyfikowany')));
  assert.throws(() => appendPrediction(chain, { targetDay: '2026-12-08', modelVersionId: 'u', config: DEFAULTS.uniform, fingerprint: 'u', tickets: [], dist, now }));
  const ev = evaluatePrediction(chain[0], makeDraw({ date: '2026-12-11', main: [1, 2, 3, 10, 20], euro: [1, 9] }));
  assert.deepEqual(ev.mainHits, [3]); assert.equal(ev.bestTier, 9);
});

// ---------- samouczenie ----------
test('cykl uczenia: ocena prognoz po losowaniu, brak promocji bez przewagi', () => {
  const all = synthetic(330, 13);
  const history = all.slice(0, -1), next = all.at(-1);
  // „teraz” = dzień przed ostatnim losowaniem -> prognozy trafiają na to losowanie
  const before = new Date(new Date(next.date + 'T08:00:00Z').getTime() - 86400000 * (next.date.endsWith('') ? 1 : 1));
  let s = newState(before);
  s = runCycle(s, history, { now: before, config: { optimizationBudget: 4, familiesPerCycle: 1 } });
  assert.equal(s.cycles.length, 1);
  const target = s.ledger[0].targetDay;
  assert.ok(s.ledger.length >= 9 && s.ledger.every((r) => r.targetDay === target));
  assert.equal(champion(s).family, 'uniform');
  // nowe losowanie (dokładnie w dniu prognozy) -> drugi cykl ocenia prognozy
  const drawn = makeDraw({ date: target, main: next.main, euro: next.euro.map((x) => Math.min(x, rulesFor(target).euroMax)) });
  const after = new Date(drawInstant(target).getTime() + 3600e3);
  const s2 = runCycle(s, [...history, drawn], { newDraws: 1, now: after, config: { optimizationBudget: 4, familiesPerCycle: 1 } });
  assert.equal(s2.evaluations.length, s.ledger.length);
  assert.equal(champion(s2).family, 'uniform');
  const sum = learningSummary(s2);
  assert.equal(sum.chainOk, true); assert.equal(sum.cycles, 2); assert.ok(sum.experiments > 0);
  assert.ok(s2.ledger.length > s.ledger.length); // nowe prognozy na kolejne losowanie
  assert.equal(s.cycles.length, 1); // stan wejściowy niezmieniony
});
test('model referencyjny nie może zostać wyłączony; podział chronologiczny', () => {
  const s = newState(); setEnabled(s, 'uniform-v1', false);
  assert.equal(s.versions.find((v) => v.id === 'uniform-v1').enabled, true);
  const sp = chronoSplit(800); assert.ok(sp.validation[1] === sp.holdout[0] && sp.holdout[1] === 800 && sp.validation[0] >= 100);
});

// ---------- budżet ----------
test('budżet: limit i komunikaty bez zachęt', () => {
  const now = new Date('2026-12-10T12:00:00');
  const s = summarizeBudget([{ date: '2026-12-02T10:00:00', lines: 4, costPerLine: 12.5 }, { date: '2026-11-02T10:00:00', lines: 2, costPerLine: 12.5 }], [{ date: '2026-12-05T10:00:00', amount: 20 }], 40, now);
  assert.equal(s.spent, 75); assert.equal(s.month, 50); assert.ok(s.exceeded); assert.ok(!/odrob|odzysk/i.test(s.message));
  close(s.roi, (20 - 75) / 75, 1e-12);
});

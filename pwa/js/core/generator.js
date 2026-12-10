// Generator zestawów – port EJCore/Generator. Scoring modelu jest ŚCIŚLE oddzielony od rzeczywistego
// prawdopodobieństwa wygranej, które jest identyczne dla każdego zestawu.
import { CURRENT, combinations, jackpotProbability, anyPrizeProbability } from './rules.js';
import { makeModel, ticketsFrom, DEFAULTS, FAMILIES, fingerprint } from './models.js';
import { Rng } from './rng.js';

export const MODES = {
  random: 'Random Selection', statistical: 'Statistical Selection', aiEnsemble: 'AI Ensemble', historicalFrequency: 'Historical Frequency', custom: 'Custom Strategy',
};
export const DEFAULT_CUSTOM = { base: DEFAULTS.uniform, even: [0, 5], low: [0, 5], sum: [15, 240], allowConsecutive: true };

export function customAccepts(t, s) {
  const even = t.main.filter((x) => x % 2 === 0).length, low = t.main.filter((x) => x <= 25).length, sum = t.main.reduce((a, b) => a + b, 0);
  const cons = t.main.some((x, i) => i > 0 && x - t.main[i - 1] === 1);
  return even >= s.even[0] && even <= s.even[1] && low >= s.low[0] && low <= s.low[1] && sum >= s.sum[0] && sum <= s.sum[1] && (s.allowConsecutive || !cons);
}

export class GeneratorError extends Error {}

export function generate(req, history, rules = CURRENT, rng = new Rng()) {
  const { mode = 'random', count = 1, excludedMain = new Set(), lockedMain = new Set(), excludedEuro = new Set(), lockedEuro = new Set(),
    custom = DEFAULT_CUSTOM, statisticalModel = DEFAULTS.bayesian, ensembleModel = DEFAULTS.ensemble } = req;
  if (!(count >= 1 && count <= 10)) throw new GeneratorError('Liczba zestawów musi wynosić 1–10');
  const lm = new Set([...lockedMain].filter((x) => !excludedMain.has(x))), le = new Set([...lockedEuro].filter((x) => !excludedEuro.has(x)));
  if (lm.size > rules.mainCount || le.size > rules.euroCount) throw new GeneratorError('Zablokowano więcej liczb, niż mieści zestaw');
  if (rules.mainMax - excludedMain.size < rules.mainCount || rules.euroMax - excludedEuro.size < rules.euroCount) throw new GeneratorError('Po wykluczeniach zostało za mało liczb');
  const mc = { random: DEFAULTS.uniform, statistical: statisticalModel, aiEnsemble: ensembleModel, historicalFrequency: DEFAULTS.frequency, custom: custom.base }[mode];
  const model = makeModel(mc);
  const dist = model.distribution(history, rules);
  const out = [], seen = new Set();
  for (let a = 0; out.length < count && a < 5000; a++) {
    const [t] = ticketsFrom(dist, 1, rng, { excludedMain, lockedMain: lm, excludedEuro, lockedEuro: le });
    if (!t) break;
    if (mode === 'custom' && !customAccepts(t, custom)) continue;
    const k = t.main.join('-') + '|' + t.euro.join('-');
    if (!seen.has(k)) { seen.add(k); out.push(t); }
  }
  if (!out.length) throw new GeneratorError(mode === 'custom' ? 'Filtry strategii są zbyt restrykcyjne – nie znaleziono zestawów' : 'Po wykluczeniach zostało za mało liczb');
  const uM = rules.mainCount / rules.mainMax;
  return out.map((t) => ({
    ticket: t, mode, model: fingerprint(mc), modelName: FAMILIES[mc.family].name,
    score: t.main.reduce((a, x) => a + dist.main[x - 1] / uM, 0) / t.main.length,
    jackpotProbability: jackpotProbability(rules), anyPrizeProbability: anyPrizeProbability(rules),
    rationale: rationale(t, mode, mc, dist, rules, { lockedMain, lockedEuro, excludedMain, excludedEuro }),
  }));
}

function rationale(t, mode, mc, dist, rules, req) {
  const r = [];
  const uM = rules.mainCount / rules.mainMax;
  if (mode === 'random') r.push('Losowanie jednostajne: każda liczba ma identyczną szansę (generator zasiewany kryptograficznym crypto.getRandomValues).');
  else {
    r.push(`Liczby losowane proporcjonalnie do prawdopodobieństw modelu ${FAMILIES[mc.family].name} (${fingerprint(mc)}).`);
    r.push('Prawdopodobieństwa włączenia wg modelu: ' + t.main.map((x) => `${x}: ${dist.main[x - 1].toFixed(3)} (×${(dist.main[x - 1] / uM).toFixed(2)})`).join(', ') + '. Wartość losowa: 0,100.');
  }
  if (mode === 'custom') r.push('Zastosowano filtry strategii własnej (parzyste/niskie/suma/liczby kolejne).');
  if (req.lockedMain.size || req.lockedEuro.size) r.push(`Zablokowane liczby: ${[...req.lockedMain, ...req.lockedEuro].join(', ')}.`);
  if (req.excludedMain.size || req.excludedEuro.size) r.push(`Wykluczono ${req.excludedMain.size + req.excludedEuro.size} liczb.`);
  const even = t.main.filter((x) => x % 2 === 0).length, sum = t.main.reduce((a, b) => a + b, 0);
  r.push(`Struktura: ${even} parzystych, ${5 - even} nieparzystych, suma ${sum} (średnia teoretyczna 127,5).`);
  r.push(`Prawdopodobieństwo głównej wygranej: 1 : ${combinations(rules).toLocaleString('pl-PL')} – takie samo dla KAŻDEGO zestawu, niezależnie od metody.`);
  return r;
}

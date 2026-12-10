// Monte Carlo: losowania symulowane uczciwym generatorem; strategie generują zestawy wg swoich rozkładów.
// Liczby kodowane jako maski bitowe (2×32 bity) – trafienia liczone popcountem.
import { CURRENT, tiers as tierList, tierOf } from './rules.js';
import { wilson, normalQuantile, hypergeometric } from './math.js';
import { goodnessOfFit } from './stats.js';
import { weightedSubset, Rng } from './rng.js';

const popcnt = (x) => { x -= (x >>> 1) & 0x55555555; x = (x & 0x33333333) + ((x >>> 2) & 0x33333333); return (((x + (x >>> 4)) & 0x0F0F0F0F) * 0x01010101) >>> 24; };

function uniformMask(n, k, rng) {
  let lo = 0, hi = 0, c = 0;
  while (c < k) {
    const x = rng.int(1, n);
    if (x <= 31) { const b = 1 << x; if (!(lo & b)) { lo |= b; c++; } }
    else { const b = 1 << (x - 32); if (!(hi & b)) { hi |= b; c++; } }
  }
  return [lo >>> 0, hi >>> 0];
}
function toMask(xs) { let lo = 0, hi = 0; for (const x of xs) { if (x <= 31) lo |= 1 << x; else hi |= 1 << (x - 32); } return [lo >>> 0, hi >>> 0]; }

export function simulate(dist, isUniform, sims, ticketsPer, seed, rules = CURRENT, onProgress = null) {
  const rng = new Rng(seed);
  const acc = { main: new Array(6).fill(0), euro: new Array(3).fill(0), tiers: new Array(13).fill(0), tickets: 0, hs: 0, hq: 0 };
  for (let i = 0; i < sims; i++) {
    const [dl, dh] = uniformMask(rules.mainMax, 5, rng), [el] = uniformMask(rules.euroMax, 2, rng);
    for (let t = 0; t < ticketsPer; t++) {
      const [tl, th] = isUniform ? uniformMask(rules.mainMax, 5, rng) : toMask(weightedSubset(5, dist.main, rng));
      const [tel] = isUniform ? uniformMask(rules.euroMax, 2, rng) : toMask(weightedSubset(2, dist.euro, rng));
      const hm = popcnt(dl & tl) + popcnt(dh & th), he = popcnt(el & tel);
      acc.main[hm]++; acc.euro[he]++; acc.tiers[tierOf(hm, he)]++; acc.tickets++; acc.hs += hm; acc.hq += hm * hm;
    }
    if (onProgress && i % 20000 === 0) onProgress(i / sims);
  }
  return acc;
}

export function summarize(name, acc, rules = CURRENT) {
  const n = acc.tickets;
  const tiers = tierList(rules).map((t) => ({ ...t, count: acc.tiers[t.tier], estimate: n ? acc.tiers[t.tier] / n : 0, ci: wilson(acc.tiers[t.tier], n) }));
  const anyCount = acc.tiers.slice(1).reduce((a, b) => a + b, 0);
  const m = n ? acc.hs / n : 0, v = n > 1 ? (acc.hq - n * m * m) / (n - 1) : 0, se = Math.sqrt(Math.max(0, v) / Math.max(1, n)), z = normalQuantile(0.975);
  const theo = [0, 1, 2, 3, 4, 5].map((k) => hypergeometric(k, rules.mainMax, 5, 5));
  const gof = goodnessOfFit(name, ['0', '1', '2', '3', '4', '5'], acc.main, theo);
  return { name, tickets: n, mainHits: acc.main, euroHits: acc.euro, tiers, anyPrizeRate: n ? anyCount / n : 0, anyPrizeCI: wilson(anyCount, n),
    meanMainHits: m, meanMainHitsCI: { lower: m - z * se, upper: m + z * se }, chiSquare: gof.chiSquare, pValue: gof.pValue, theoretical: theo };
}

export const MC_NOTE = 'Losowania symulowane uczciwym generatorem. Przy niezależnych losowaniach rozkład trafień każdej strategii jest identyczny z teoretycznym – różnice mieszczą się w przedziałach ufności.';

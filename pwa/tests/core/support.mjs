// Dane SYNTETYCZNE (uczciwy generator) – wyłącznie do testów. Daty zgodne z harmonogramem i okresami zasad.
import { Rng, uniformSubset } from '../../js/core/rng.js';
import { rulesFor, isoWeekday, addDays, FIRST_DRAW } from '../../js/core/rules.js';
import { makeDraw } from '../../js/core/data.js';

export function synthetic(n, seed = 1, start = FIRST_DRAW) {
  const rng = new Rng(seed), out = [];
  let iso = start;
  while (out.length < n) {
    const r = rulesFor(iso);
    if (r && r.weekdays.includes(isoWeekday(iso))) out.push(makeDraw({ date: iso, number: out.length + 1, main: uniformSubset(5, 50, rng), euro: uniformSubset(2, r.euroMax, rng), source: 'synthetic' }));
    iso = addDays(iso, 1);
  }
  return out;
}
/** Dane z wbudowanym sygnałem (liczby 1–5 częstsze) – do sprawdzenia, że metoda WYKRYWA prawdziwą przewagę. */
export function biased(n, seed = 3) {
  const rng = new Rng(seed);
  const w = Array.from({ length: 50 }, (_, i) => (i < 5 ? 2.2 : 1));
  return synthetic(n, seed).map((d) => {
    const pool = new Set();
    while (pool.size < 5) { let r = rng.next() * w.reduce((a, b, i) => a + (pool.has(i + 1) ? 0 : b), 0); for (let i = 0; i < 50; i++) { if (pool.has(i + 1)) continue; r -= w[i]; if (r < 0) { pool.add(i + 1); break; } } }
    return { ...d, main: [...pool].sort((a, b) => a - b) };
  });
}

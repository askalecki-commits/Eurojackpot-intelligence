// Dane SYNTETYCZNE (uczciwy generator) do wypróbowania aplikacji bez klucza API. To NIE są prawdziwe wyniki.
import { Rng, uniformSubset } from './core/rng.js';
import { rulesFor, isoWeekday, addDays, FIRST_DRAW, helsinkiToday } from './core/rules.js';
import { makeDraw } from './core/data.js';

export function syntheticDraws(maxCount = 2000) {
  const rng = new Rng(), out = [], today = addDays(helsinkiToday(), -1);
  for (let iso = FIRST_DRAW; iso <= today && out.length < maxCount; iso = addDays(iso, 1)) {
    const r = rulesFor(iso);
    if (r && r.weekdays.includes(isoWeekday(iso))) out.push(makeDraw({ date: iso, main: uniformSubset(5, 50, rng), euro: uniformSubset(2, r.euroMax, rng), source: 'SYNTETYCZNE (demo)' }));
  }
  return out;
}

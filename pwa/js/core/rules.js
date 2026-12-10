// Zasady gry (zweryfikowane: Wikipedia „Eurojackpot”, lotto.pl):
// 2012-03-23 start, 5 z 50 + 2 z 8, losowania w piątki;
// 2014-10-10 liczby dodatkowe 2 z 10; 2022-03-25 2 z 12 oraz losowania we wtorki i piątki.
import { choose, hypergeometric } from './math.js';

export const RULES = [
  { id: 'EJ-2012', name: '5/50 + 2/8 (2012–2014)', from: '2012-03-23', to: '2014-10-09', mainMax: 50, mainCount: 5, euroMax: 8, euroCount: 2, weekdays: [5] },
  { id: 'EJ-2014', name: '5/50 + 2/10 (2014–2022)', from: '2014-10-10', to: '2022-03-24', mainMax: 50, mainCount: 5, euroMax: 10, euroCount: 2, weekdays: [5] },
  { id: 'EJ-2022', name: '5/50 + 2/12 (od 2022)', from: '2022-03-25', to: null, mainMax: 50, mainCount: 5, euroMax: 12, euroCount: 2, weekdays: [2, 5] },
];
export const FIRST_DRAW = '2012-03-23';
export const CURRENT = RULES[RULES.length - 1];
export const rulesById = (id) => RULES.find((r) => r.id === id) || null;
export const rulesFor = (iso) => RULES.find((r) => iso >= r.from && (r.to === null || iso <= r.to)) || null;
export const combinations = (r) => choose(r.mainMax, r.mainCount) * choose(r.euroMax, r.euroCount);
export const jackpotProbability = (r) => 1 / combinations(r);

// 12 klas wygranych (kolejność oficjalna)
export const TIER_DEF = [[5, 2], [5, 1], [5, 0], [4, 2], [4, 1], [3, 2], [4, 0], [2, 2], [3, 1], [3, 0], [1, 2], [2, 1]];
export function tierOf(main, euro) {
  const i = TIER_DEF.findIndex(([m, e]) => m === main && e === euro);
  return i < 0 ? 0 : i + 1;
}
export function tierProbability(main, euro, r = CURRENT) {
  return hypergeometric(main, r.mainMax, r.mainCount, r.mainCount) * hypergeometric(euro, r.euroMax, r.euroCount, r.euroCount);
}
export const tiers = (r = CURRENT) => TIER_DEF.map(([m, e], i) => ({ tier: i + 1, label: `${m}+${e}`, main: m, euro: e, probability: tierProbability(m, e, r) }));
export const anyPrizeProbability = (r = CURRENT) => tiers(r).reduce((a, t) => a + t.probability, 0);
export const expectedMainHits = (r = CURRENT) => (r.mainCount * r.mainCount) / r.mainMax;

// ---------- Kalendarz i strefa czasowa losowań (Helsinki) ----------
const TZ = 'Europe/Helsinki';
export const DRAW_TIME = { 2: [21, 0], 5: [21, 0] }; // godzina losowania (czas helsiński); wyniki zwykle do ok. 21:30

export function isoWeekday(iso) {
  const d = new Date(iso + 'T12:00:00Z').getUTCDay();
  return d === 0 ? 7 : d;
}
export function addDays(iso, n) {
  const d = new Date(iso + 'T12:00:00Z');
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}
function zonedParts(date, tz = TZ) {
  const f = new Intl.DateTimeFormat('en-CA', { timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23' });
  const p = Object.fromEntries(f.formatToParts(date).map((x) => [x.type, x.value]));
  return { iso: `${p.year}-${p.month}-${p.day}`, hour: +p.hour, minute: +p.minute, second: +p.second };
}
/** Bieżąca data kalendarzowa w Helsinkach. */
export const helsinkiToday = (now = new Date()) => zonedParts(now).iso;
/** Moment UTC odpowiadający godzinie h:m w Helsinkach danego dnia. */
export function helsinkiInstant(iso, h, m) {
  const guess = Date.UTC(+iso.slice(0, 4), +iso.slice(5, 7) - 1, +iso.slice(8, 10), h, m);
  // dwie iteracje korekty przesunięcia strefy (obsługuje zmianę czasu)
  let t = guess;
  for (let i = 0; i < 2; i++) {
    const p = zonedParts(new Date(t));
    const asUTC = Date.UTC(+p.iso.slice(0, 4), +p.iso.slice(5, 7) - 1, +p.iso.slice(8, 10), p.hour, p.minute, p.second);
    t += guess - asUTC;
  }
  return new Date(t);
}
export function drawInstant(iso) {
  const [h, m] = DRAW_TIME[isoWeekday(iso)] || [21, 0];
  return helsinkiInstant(iso, h, m);
}
/** Najbliższe losowanie, którego godzina jeszcze nie minęła. */
export function nextDrawDay(now = new Date()) {
  let iso = helsinkiToday(now);
  for (let i = 0; i < 10; i++) {
    const r = rulesFor(iso);
    if (r && r.weekdays.includes(isoWeekday(iso)) && drawInstant(iso) > now) return iso;
    iso = addDays(iso, 1);
  }
  return iso;
}
/** Wszystkie dni losowań wg harmonogramu w [fromIso, toIso]. */
export function expectedDrawDays(fromIso, toIso) {
  const out = [];
  for (let iso = fromIso; iso <= toIso; iso = addDays(iso, 1)) {
    const r = rulesFor(iso);
    if (r && r.weekdays.includes(isoWeekday(iso))) out.push(iso);
  }
  return out;
}

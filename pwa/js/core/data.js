// Model danych losowań, walidacja, scalanie bez duplikatów, braki, CSV/JSON oraz parser odpowiedzi API LOTTO.
import { rulesFor, rulesById, expectedDrawDays, addDays, FIRST_DRAW, helsinkiToday } from './rules.js';

/**
 * Losowanie: { date:'YYYY-MM-DD', number:int|null, main:[5], euro:[2], ruleSetId, jackpot:number|null,
 *              currency:'EUR'|..., source:string, updatedAt:ISO }
 */
export function makeDraw({ date, number = null, main, euro, jackpot = null, currency = null, source = 'ręcznie', updatedAt = null }) {
  const r = rulesFor(date);
  return {
    date, number: number === '' || number === undefined ? null : number === null ? null : Number(number),
    main: [...main].map(Number).sort((a, b) => a - b), euro: [...euro].map(Number).sort((a, b) => a - b),
    ruleSetId: r ? r.id : null, jackpot: jackpot === '' || jackpot === null || jackpot === undefined ? null : Number(jackpot),
    currency: currency || null, source, updatedAt: updatedAt || new Date().toISOString(),
  };
}

/** Zwraca listę błędów walidacji (pusta = poprawne). */
export function validateDraw(d, today = helsinkiToday()) {
  const errors = [];
  if (!/^\d{4}-\d{2}-\d{2}$/.test(d.date || '') || Number.isNaN(Date.parse(d.date + 'T00:00:00Z'))) { errors.push('nieprawidłowa data'); return errors; }
  if (d.date < FIRST_DRAW) errors.push('data przed pierwszym losowaniem (23.03.2012)');
  if (d.date > today) errors.push('data w przyszłości');
  const r = rulesFor(d.date);
  if (!r) { errors.push('brak zasad dla tej daty'); return errors; }
  const wd = new Date(d.date + 'T12:00:00Z').getUTCDay() || 7;
  if (!r.weekdays.includes(wd)) errors.push('dzień tygodnia niezgodny z harmonogramem losowań');
  const chk = (arr, count, max, name) => {
    if (!Array.isArray(arr) || arr.length !== count) { errors.push(`${name}: wymagane ${count} liczby`); return; }
    if (arr.some((x) => !Number.isInteger(x) || x < 1 || x > max)) errors.push(`${name}: liczby spoza zakresu 1–${max}`);
    if (new Set(arr).size !== arr.length) errors.push(`${name}: powtórzone liczby`);
  };
  chk(d.main, r.mainCount, r.mainMax, 'liczby główne');
  chk(d.euro, r.euroCount, r.euroMax, 'liczby dodatkowe');
  if (d.jackpot !== null && d.jackpot !== undefined && !(Number.isFinite(d.jackpot) && d.jackpot >= 0)) errors.push('nieprawidłowa kumulacja');
  return errors;
}

const sameNumbers = (a, b) => a.main.join() === b.main.join() && a.euro.join() === b.euro.join();

/**
 * Scala nowe losowania z istniejącymi. Klucz: data. Zwraca { draws, inserted, updated, conflicts, rejected }.
 * Konflikt (inne liczby dla tej samej daty) NIE nadpisuje istniejącego rekordu – wymaga decyzji użytkownika.
 */
export function mergeDraws(existing, incoming, today = helsinkiToday()) {
  const byDate = new Map(existing.map((d) => [d.date, d]));
  const report = { inserted: 0, updated: 0, conflicts: [], rejected: [] };
  for (const raw of incoming) {
    const d = raw.ruleSetId ? raw : makeDraw(raw);
    const errs = validateDraw(d, today);
    if (errs.length) { report.rejected.push({ draw: d, errors: errs }); continue; }
    const old = byDate.get(d.date);
    if (!old) { byDate.set(d.date, d); report.inserted++; continue; }
    if (!sameNumbers(old, d)) { report.conflicts.push({ existing: old, incoming: d }); continue; }
    // uzupełnianie brakujących pól (numer losowania, kumulacja)
    const merged = { ...old };
    let changed = false;
    if (old.number == null && d.number != null) { merged.number = d.number; changed = true; }
    if (old.jackpot == null && d.jackpot != null) { merged.jackpot = d.jackpot; merged.currency = d.currency; changed = true; }
    if (changed) { merged.updatedAt = new Date().toISOString(); byDate.set(d.date, merged); report.updated++; }
  }
  const draws = [...byDate.values()].sort((a, b) => (a.date < b.date ? -1 : 1));
  return { draws, ...report };
}

/** Brakujące losowania wg harmonogramu (od pierwszego posiadanego do ostatniego). */
export function missingDraws(draws, toIso = null) {
  if (!draws.length) return [];
  const have = new Set(draws.map((d) => d.date));
  const from = draws[0].date, to = toIso || draws[draws.length - 1].date;
  // ±0 dni: wyjątki (święta) przesuwają losowania rzadko; zgłaszamy je jako „brak” do weryfikacji
  return expectedDrawDays(from, to).filter((iso) => !have.has(iso) && !have.has(addDays(iso, 1)) && !have.has(addDays(iso, -1)));
}

// ---------- CSV ----------
export const CSV_HEADER = 'date,draw_number,m1,m2,m3,m4,m5,e1,e2,jackpot,currency,source';
const csvEscape = (s) => (/[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s);

export function toCSV(draws) {
  const lines = [CSV_HEADER];
  for (const d of draws) {
    lines.push([d.date, d.number ?? '', ...d.main, ...d.euro, d.jackpot ?? '', d.currency ?? '', csvEscape(d.source || '')].join(','));
  }
  return lines.join('\n') + '\n';
}

function splitCSVLine(line, sep) {
  const out = []; let cur = '', q = false;
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (q) { if (c === '"') { if (line[i + 1] === '"') { cur += '"'; i++; } else q = false; } else cur += c; }
    else if (c === '"') q = true;
    else if (c === sep) { out.push(cur); cur = ''; }
    else cur += c;
  }
  out.push(cur);
  return out.map((s) => s.trim());
}

function normalizeDate(s) {
  s = s.trim();
  let m = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/);
  if (m) return `${m[1]}-${m[2].padStart(2, '0')}-${m[3].padStart(2, '0')}`;
  m = s.match(/^(\d{1,2})[./-](\d{1,2})[./-](\d{4})$/); // DD.MM.RRRR
  if (m) return `${m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`;
  return null;
}

/** Import CSV – akceptuje format aplikacji oraz prosty „data,n1..n5,e1,e2” (separator , lub ;). */
export function fromCSV(text, defaultSource = 'import CSV') {
  const lines = text.replace(/^﻿/, '').split(/\r?\n/).filter((l) => l.trim());
  if (!lines.length) return [];
  const sep = lines[0].includes(';') && !lines[0].includes(',') ? ';' : ',';
  const head = splitCSVLine(lines[0], sep).map((h) => h.toLowerCase());
  const hasHeader = head.some((h) => /date|data/.test(h));
  const idx = (names) => names.map((n) => head.indexOf(n)).find((i) => i >= 0) ?? -1;
  const out = [];
  for (const line of lines.slice(hasHeader ? 1 : 0)) {
    const c = splitCSVLine(line, sep);
    let rec;
    if (hasHeader && head.includes('m1')) {
      const g = (n) => c[head.indexOf(n)];
      rec = { date: normalizeDate(c[idx(['date', 'data'])] || ''), number: g('draw_number') || null,
        main: ['m1', 'm2', 'm3', 'm4', 'm5'].map((k) => parseInt(g(k), 10)), euro: ['e1', 'e2'].map((k) => parseInt(g(k), 10)),
        jackpot: head.includes('jackpot') && g('jackpot') ? parseFloat(g('jackpot')) : null,
        currency: head.includes('currency') ? g('currency') || null : null,
        source: (head.includes('source') && g('source')) || defaultSource };
    } else {
      const nums = c.slice(1).map((x) => parseInt(x, 10)).filter((x) => !Number.isNaN(x));
      rec = { date: normalizeDate(c[0]), main: nums.slice(0, 5), euro: nums.slice(5, 7), source: defaultSource };
    }
    if (!rec.date) { out.push({ ...rec, date: c[0], main: rec.main || [], euro: rec.euro || [], ruleSetId: null, _invalid: true }); continue; }
    out.push(makeDraw(rec));
  }
  return out;
}

export function toJSON(draws) {
  return JSON.stringify({ format: 'eurojackpot-intelligence/draws', version: 1, exportedAt: new Date().toISOString(), draws }, null, 1);
}
export function fromJSON(text) {
  const obj = JSON.parse(text);
  const list = Array.isArray(obj) ? obj : obj.draws || [];
  return list.map((d) => makeDraw({ date: normalizeDate(String(d.date || d.day || '')) || String(d.date), number: d.number ?? d.drawNumber ?? d.draw_number ?? null,
    main: d.main || d.numbers || [], euro: d.euro || d.euroNumbers || [], jackpot: d.jackpot ?? null, currency: d.currency ?? null,
    source: d.source || 'import JSON', updatedAt: d.updatedAt || null }));
}

/**
 * Tolerancyjny parser odpowiedzi API developers.lotto.pl: przechodzi rekurencyjnie po JSON i zbiera
 * węzły z gameType = EuroJackpot, drawDate, resultsJson (5 liczb) i specialResults (2 liczby).
 * Nazwy pól zgodne ze specyfikacją LOTTO OpenAPI v1.0 (DrawResultsGrouped → results[ListItemModel]).
 */
export function parseLottoJson(payload, source = 'developers.lotto.pl') {
  const found = new Map(), eraMismatch = [];
  const ints = (v) => {
    if (Array.isArray(v)) { const a = v.map((x) => parseInt(x, 10)); return a.some(Number.isNaN) ? null : a; }
    if (typeof v === 'string') { const a = v.split(/[;,\s]+/).filter(Boolean).map((x) => parseInt(x, 10)); return a.some(Number.isNaN) ? null : a; }
    return null;
  };
  const walk = (node, date, number, newEra = null) => {
    if (Array.isArray(node)) { node.forEach((x) => walk(x, date, number, newEra)); return; }
    if (!node || typeof node !== 'object') return;
    date = node.drawDate ?? date;
    number = node.drawSystemId ?? number;
    if (typeof node.isNewEuroJackpotDraw === 'boolean') newEra = node.isNewEuroJackpotDraw;
    const gt = String(node.gameType ?? '').toLowerCase().replace(/[_\s]/g, '');
    const m = ints(node.resultsJson), e = ints(node.specialResults);
    if (gt === 'eurojackpot' && m && e && m.length === 5 && e.length === 2 && date) {
      const iso = String(date).slice(0, 10);
      // kontrola krzyżowa: flaga API „losowanie po 2022-03-25” powinna zgadzać się z datą (±1 dzień na strefę czasową);
      // niezgodność tylko raportujemy – o ważności rekordu decyduje walidacja liczb wg zasad z danej daty.
      if (newEra !== null && (newEra ? iso < '2022-03-24' : iso > '2022-03-26')) eraMismatch.push(iso);
      if (!found.has(iso)) found.set(iso, makeDraw({ date: iso, number, main: m, euro: e, source }));
    }
    for (const v of Object.values(node)) if (v && typeof v === 'object') walk(v, date, number, newEra);
  };
  walk(payload);
  const out = [...found.values()].sort((a, b) => (a.date < b.date ? -1 : 1));
  if (eraMismatch.length) { out.eraMismatch = eraMismatch; console.warn(`API LOTTO: flaga isNewEuroJackpotDraw niezgodna z datą: ${eraMismatch.join(', ')}`); }
  return out;
}

/**
 * Źródło bez klucza: oficjalne archiwum wyników LOTTO Bayern (Staatliche Lotterieverwaltung in Bayern – jeden
 * z organizatorów Eurojackpot), plik ZIP z plikiem TXT; każdy wiersz zaczyna się od „DD MM RRRR”, dalej 5 liczb
 * głównych i 2 liczby Euro (kolejne pola – ignorowane). „Alle Angaben ohne Gewähr” – dane weryfikujemy regułami gry.
 */
export const BAYERN_ARCHIVE_URL = 'https://www.lotto-bayern.de/static/gamebroker_2/de/download_files/archiv_eurojackpot.zip';
export const BAYERN_SOURCE = 'LOTTO Bayern – archiwum Eurojackpot';

export function parseBayernArchive(text, source = BAYERN_SOURCE) {
  const out = new Map(), rejected = [];
  for (const raw of String(text).split(/\r?\n/)) {
    const line = raw.trim();
    if (!/^\d{1,2}[\s.;,]+\d{1,2}[\s.;,]+\d{4}\b/.test(line)) continue;
    const t = line.match(/\d+/g).map(Number);
    if (t.length < 10) { rejected.push(line); continue; }
    const [day, month, year] = t;
    const date = `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
    const d = makeDraw({ date, main: t.slice(3, 8), euro: t.slice(8, 10), source });
    if (validateDraw(d).length) { rejected.push(line); continue; }
    out.set(date, d);
  }
  const draws = [...out.values()].sort((a, b) => (a.date < b.date ? -1 : 1));
  draws.rejected = rejected;
  return draws;
}

/**
 * Oficjalne API – specyfikacja „LOTTO OpenAPI v1.0”, tag „Wyniki” (developers.lotto.pl, sprawdzona 2026-12-17):
 * - GET /api/open/v1/lotteries/draw-results/by-gametype?game=…&index=&size=&sort=&order= – pełna historia gry,
 *   stronicowana (odpowiedź Pagination{totalRows, showMorePossible, items[DrawResultsGrouped]}). Uwaga: parametr `game`.
 * - GET /api/open/v1/lotteries/draw-results/last-results-per-game?gameType=EuroJackpot – ostatnie losowanie (tablica).
 * - `sort` to nazwa właściwości elementu `items` (camelCase: drawDate, drawSystemId).
 * - Uwierzytelnienie: securityScheme = nagłówek `secret: <klucz>`; parametry operacji opisują też nagłówek
 *   `Authorization` z przykładem „secret: {value}” – wysyłamy oba.
 * - Odpowiedzi nie zawierają kwot kumulacji ani wygranych (tylko liczby).
 */
export const DEFAULT_API = {
  baseURL: 'https://developers.lotto.pl',
  template: '/api/open/v1/lotteries/draw-results/by-gametype?game=EuroJackpot&index={index}&size={size}&sort=drawDate&order=DESC',
  latest: '/api/open/v1/lotteries/draw-results/last-results-per-game?gameType=EuroJackpot',
};
/** Wcześniejsze domyślne szablony – zapisane ustawienia są migrowane do bieżącego. */
export const LEGACY_TEMPLATES = [
  '/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot&drawDate={date}&index={index}&size={size}&sort=DrawSystemId&order=DESC',
  '/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot&drawDate={date}&index=1&size=10&sort=drawDate&order=DESC',
];
export const migrateTemplate = (t) => (!t || LEGACY_TEMPLATES.includes(t) ? DEFAULT_API.template : t);

export function lottoURL(baseURL, template, { index = 1, size = 100, date = helsinkiToday() } = {}) {
  if (!/^https:\/\//.test(baseURL)) throw new Error('Dozwolone są wyłącznie połączenia HTTPS');
  return baseURL + template.replace('{index}', String(index)).replace('{size}', String(size)).replace('{date}', date);
}
export const lottoHeaders = (apiKey) => ({ secret: apiKey, Authorization: `secret: ${apiKey}`, accept: 'application/json' });

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function getJSON(url, apiKey, fetchImpl) {
  let res;
  for (let attempt = 0; ; attempt++) {
    res = await fetchImpl(url, { headers: lottoHeaders(apiKey) });
    if ((res.status === 429 || res.status >= 500) && attempt < 3) { await sleep(1000 * 2 ** (attempt + 1)); continue; }
    break;
  }
  if (res.status === 401 || res.status === 403) throw new Error(`API LOTTO: odrzucony klucz (HTTP ${res.status})`);
  if (res.status === 404) return null; // „Nie znaleziono wyników/gry”
  if (!res.ok) throw new Error(`API LOTTO: HTTP ${res.status}`);
  return res.json();
}

/**
 * Pobiera wyniki z oficjalnego API.
 * - Gdy znamy ostatnie zapisane losowanie (`stopAt`): najpierw szybkie `last-results-per-game`; jeśli wynik to
 *   kolejne oczekiwane losowanie (brak luki) – koniec, inaczej dociągamy historię stronami do `stopAt`.
 * - Bez `stopAt`: pełna historia stronami `by-gametype` (sort drawDate DESC) do końca listy.
 */
export async function fetchLottoHistory({ apiKey, baseURL = DEFAULT_API.baseURL, template = DEFAULT_API.template, latest = DEFAULT_API.latest,
  stopAt = null, pageSize = 100, maxPages = 40, fetchImpl = globalThis.fetch, onProgress = null }) {
  if (!apiKey) throw new Error('Brak klucza API LOTTO');
  template = migrateTemplate(template);
  lottoURL(baseURL, template); // walidacja HTTPS
  const all = new Map();
  if (stopAt && latest) {
    const last = parseLottoJson(await getJSON(lottoURL(baseURL, latest), apiKey, fetchImpl) ?? []);
    const top = last.at(-1);
    if (!top || top.date <= stopAt) return [];
    last.forEach((d) => all.set(d.date, d));
    const expected = expectedDrawDays(addDays(stopAt, 1), top.date);
    if (expected.length <= 1) return [...all.values()];
  }
  let total = Infinity;
  for (let index = 1; index <= maxPages; index++) {
    const json = await getJSON(lottoURL(baseURL, template, { index, size: pageSize }), apiKey, fetchImpl);
    if (!json) break;
    const page = parseLottoJson(json);
    if (typeof json.totalRows === 'number') total = json.totalRows;
    const fresh = page.filter((d) => !all.has(d.date));
    page.forEach((d) => all.set(d.date, d));
    onProgress?.({ index, found: all.size, total });
    if (!page.length || !fresh.length) break;
    if (stopAt && page[0].date <= stopAt) break;
    if (json.showMorePossible === false || index * pageSize >= total) break;
  }
  return [...all.values()].filter((d) => !stopAt || d.date > stopAt).sort((a, b) => (a.date < b.date ? -1 : 1));
}

export { rulesById };

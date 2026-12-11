#!/usr/bin/env node
// Automatyczna aktualizacja wyników i cykl samouczenia – uruchamiane przez GitHub Actions po każdym losowaniu.
//   LOTTO_API_KEY=… node pwa/scripts/update-data.mjs            pobranie z oficjalnego API + uczenie
//   node pwa/scripts/update-data.mjs --import plik.csv|plik.json   zasilenie historii z pliku (np. eksport z aplikacji)
//   node pwa/scripts/update-data.mjs --learn                       wymuszenie cyklu uczenia bez nowych danych
// Wynik: pwa/data/draws.json oraz pwa/data/learning-state.json (łańcuch prognoz SHA-256 – historia git dowodzi daty zapisu).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { mergeDraws, missingDraws, fetchLottoHistory, fromCSV, fromJSON, DEFAULT_API } from '../js/core/data.js';
import { newState, runCycle, learningSummary } from '../js/core/learning.js';
import { verifyChain } from '../js/core/ledger.js';

const dir = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'data');
const drawsFile = path.join(dir, 'draws.json'), stateFile = path.join(dir, 'learning-state.json');
const args = process.argv.slice(2);
const readJSON = (f, d) => (fs.existsSync(f) ? JSON.parse(fs.readFileSync(f, 'utf8')) : d);

const current = readJSON(drawsFile, { draws: [] });
let incoming = [], source = current.source || null;
const imp = args.indexOf('--import');
if (imp >= 0) {
  const file = args[imp + 1], text = fs.readFileSync(file, 'utf8');
  incoming = file.endsWith('.json') ? fromJSON(text) : fromCSV(text, 'import: ' + path.basename(file));
  console.log(`Import z pliku ${file}: ${incoming.length} rekordów`);
} else if (process.env.LOTTO_API_KEY) {
  // API zwraca wyniki pojedynczego dnia: pierwsze uruchomienie pobiera całe archiwum dzień po dniu (~1500 zapytań,
  // z przerwą 250 ms), kolejne – tylko dni po ostatnim zapisanym losowaniu oraz ewentualne luki.
  const last = current.draws.at(-1)?.date || null;
  const opts = { apiKey: process.env.LOTTO_API_KEY, baseURL: process.env.LOTTO_API_BASE || DEFAULT_API.baseURL,
    template: process.env.LOTTO_HISTORY_TEMPLATE || DEFAULT_API.template, delayMs: 250,
    onProgress: ({ day, requests, found }) => { if (requests % 100 === 0) console.log(`  … ${requests} zapytań, ostatnio ${day}, znaleziono ${found}`); } };
  incoming = await fetchLottoHistory({ ...opts, stopAt: last });
  const gaps = last ? missingDraws(current.draws) : [];
  if (gaps.length) {
    console.log(`Uzupełnianie luk: ${gaps.length} dni`);
    incoming = incoming.concat(await fetchLottoHistory({ ...opts, dates: gaps }));
  }
  source = 'developers.lotto.pl (oficjalne API LOTTO)';
  console.log(`API LOTTO: pobrano ${incoming.length} losowań (od ${incoming[0]?.date ?? '–'} do ${incoming.at(-1)?.date ?? '–'})`);
} else {
  console.log('Brak LOTTO_API_KEY – pomijam pobieranie (dodaj sekret repozytorium, patrz docs/LOTTO_API_KEY.md).');
}

const merged = mergeDraws(current.draws.map((d) => ({ ...d })), incoming);
console.log(`Scalanie: nowe ${merged.inserted}, uzupełnione ${merged.updated}, konflikty ${merged.conflicts.length}, odrzucone ${merged.rejected.length}`);
merged.conflicts.forEach((c) => console.log(`  KONFLIKT ${c.existing.date}: ${c.existing.main}+${c.existing.euro} vs ${c.incoming.main}+${c.incoming.euro}`));
merged.rejected.slice(0, 10).forEach((r) => console.log(`  ODRZUCONO ${r.draw.date}: ${r.errors.join('; ')}`));
if (merged.inserted || merged.updated) {
  fs.writeFileSync(drawsFile, JSON.stringify({ format: 'eurojackpot-intelligence/draws', version: 1, updatedAt: new Date().toISOString(), source, draws: merged.draws }));
}

let state = readJSON(stateFile, null);
if (state && verifyChain(state.ledger).length) { console.error('Łańcuch prognoz naruszony – przerywam.'); process.exit(2); }
const shouldLearn = merged.draws.length >= 50 && (merged.inserted > 0 || !state || args.includes('--learn'));
if (shouldLearn) {
  const t0 = Date.now();
  state = runCycle(state || newState(), merged.draws, { newDraws: merged.inserted, trigger: 'GitHub Actions', progress: (label) => process.stdout.write(`  · ${label}\n`) });
  fs.writeFileSync(stateFile, JSON.stringify(state));
  const s = learningSummary(state);
  console.log(`Cykl ${s.cycles} w ${((Date.now() - t0) / 1000).toFixed(1)} s. Mistrz: ${s.champion.id}. Prognozy: ${s.predictions}, ocenione: ${s.evaluated}. Łańcuch: ${s.chainOk ? 'OK' : 'NARUSZONY'}.`);
  console.log('Werdykt: ' + (s.verdict || '–'));
} else console.log('Bez nowych losowań – cykl uczenia pominięty.');

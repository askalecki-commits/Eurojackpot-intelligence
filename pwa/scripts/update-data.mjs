#!/usr/bin/env node
// Automatyczna aktualizacja wyników i cykl samouczenia – uruchamiane przez GitHub Actions po każdym losowaniu.
//   LOTTO_API_KEY=… node pwa/scripts/update-data.mjs            pobranie z oficjalnego API + uczenie
//   node pwa/scripts/update-data.mjs --import plik.csv|plik.json   zasilenie historii z pliku (np. eksport z aplikacji)
//   node pwa/scripts/update-data.mjs --learn                       wymuszenie cyklu uczenia bez nowych danych
// Wynik: pwa/data/draws.json oraz pwa/data/learning-state.json (łańcuch prognoz SHA-256 – historia git dowodzi daty zapisu).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { mergeDraws, missingDraws, fetchLottoHistory, fromCSV, fromJSON, DEFAULT_API, parseBayernArchive, BAYERN_ARCHIVE_URL, BAYERN_SOURCE } from '../js/core/data.js';
import { unzip } from './unzip.mjs';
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
} else {
  // 1) Źródło bez klucza: oficjalne archiwum wyników LOTTO Bayern (plik ZIP z TXT).
  const sources = [];
  if (process.env.EJ_SKIP_ARCHIVE !== '1') {
    try {
      const url = process.env.EJ_ARCHIVE_URL || BAYERN_ARCHIVE_URL;
      const res = await fetch(url, { headers: { 'User-Agent': 'EuroJackpotIntelligence/1.2 (+github.com/askalecki-commits/Eurojackpot-intelligence)' } });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const files = unzip(Buffer.from(await res.arrayBuffer())).filter((f) => /\.(txt|csv)$/i.test(f.name));
      if (!files.length) throw new Error('brak pliku TXT w archiwum');
      const archive = parseBayernArchive(files.map((f) => f.data.toString('latin1')).join('\n'));
      console.log(`Archiwum LOTTO Bayern (${files.map((f) => f.name).join(', ')}): ${archive.length} losowań (${archive[0]?.date ?? '–'} … ${archive.at(-1)?.date ?? '–'}), odrzucone wiersze: ${archive.rejected.length}`);
      archive.rejected.slice(0, 5).forEach((l) => console.log('  ODRZUCONY WIERSZ: ' + l));
      incoming = incoming.concat(archive); sources.push(BAYERN_SOURCE);
    } catch (e) { console.log(`Archiwum LOTTO Bayern niedostępne: ${e.message}`); }
  }
  // 2) Opcjonalnie oficjalne API LOTTO (gdy jest klucz) – kontrola krzyżowa i szybsza aktualizacja.
  if (process.env.LOTTO_API_KEY) {
    try {
      const last = current.draws.at(-1)?.date || null;
      const gaps = last ? missingDraws(current.draws) : [];
      const api = await fetchLottoHistory({ apiKey: process.env.LOTTO_API_KEY, baseURL: process.env.LOTTO_API_BASE || DEFAULT_API.baseURL,
        template: process.env.LOTTO_HISTORY_TEMPLATE || DEFAULT_API.template, latest: process.env.LOTTO_LATEST_TEMPLATE || DEFAULT_API.latest,
        stopAt: gaps.length ? null : last });
      console.log(`API LOTTO: pobrano ${api.length} losowań`);
      incoming = incoming.concat(api); sources.push('developers.lotto.pl (oficjalne API LOTTO)');
    } catch (e) { console.log(`API LOTTO: ${e.message}`); }
  } else console.log('Brak LOTTO_API_KEY – korzystam tylko ze źródła bez klucza.');
  if (sources.length) source = sources.join(' + ');
}

const merged = mergeDraws(current.draws.map((d) => ({ ...d })), incoming);
console.log(`Scalanie: nowe ${merged.inserted}, uzupełnione ${merged.updated}, konflikty ${merged.conflicts.length}, odrzucone ${merged.rejected.length}`);
merged.conflicts.forEach((c) => console.log(`  KONFLIKT ${c.existing.date}: ${c.existing.main}+${c.existing.euro} vs ${c.incoming.main}+${c.incoming.euro}`));
merged.rejected.slice(0, 10).forEach((r) => console.log(`  ODRZUCONO ${r.draw.date}: ${r.errors.join('; ')}`));
const dryRun = args.includes('--dry-run');
if (dryRun) {
  console.log('--dry-run: bez zapisu. Ostatnie 5 losowań po scaleniu:');
  merged.draws.slice(-5).forEach((d) => console.log(`  ${d.date}  ${d.main.join(' ')}  +  ${d.euro.join(' ')}  [${d.source}]`));
  process.exit(0);
}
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

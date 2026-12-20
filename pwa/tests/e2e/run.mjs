// Kompleksowe testy funkcjonalne PWA w przeglądarce (Playwright, emulacja iPhone'a).
//   node tests/e2e/run.mjs            (lokalnie: używa Chrome z systemu lub przeglądarki Playwright)
// Każda zakładka jest otwierana i używana jak przez użytkownika; test kończy się błędem przy wyjątku JS w konsoli.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
let pw;
try { pw = require('playwright'); } catch { pw = require(path.join(process.env.PLAYWRIGHT_PATH || '/opt/node22/lib/node_modules', 'playwright')); }
const { chromium, devices } = pw;

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.webmanifest': 'application/manifest+json', '.png': 'image/png', '.csv': 'text/csv' };
// Scenariusze 1–24 startują od pustej bazy (deterministycznie, niezależnie od opublikowanych danych);
// ostatni scenariusz włącza prawdziwy plik pwa/data/draws.json.
let realData = false;
const EMPTY = JSON.stringify({ format: 'eurojackpot-intelligence/draws', version: 1, draws: [] });
const server = http.createServer((req, res) => {
  const pathname = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (!realData && pathname.endsWith('/data/draws.json')) { res.writeHead(200, { 'content-type': 'application/json' }); return res.end(EMPTY); }
  if (!realData && pathname.endsWith('/data/learning-state.json')) { res.writeHead(404); return res.end(); }
  const p = path.join(root, pathname);
  const file = p.endsWith('/') ? path.join(p, 'index.html') : p;
  if (!file.startsWith(root) || !fs.existsSync(file)) { res.writeHead(404); return res.end(); }
  res.writeHead(200, { 'content-type': TYPES[path.extname(file)] || 'application/octet-stream' });
  fs.createReadStream(file).pipe(res);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const base = `http://127.0.0.1:${server.address().port}/`;

const exe = ['/usr/bin/google-chrome', '/usr/bin/chromium'].find((x) => fs.existsSync(x));
const browser = await chromium.launch({ executablePath: process.env.CI ? undefined : exe, args: ['--no-sandbox'] });
const ctx = await browser.newContext({ ...devices['iPhone 13'], locale: 'pl-PL', timezoneId: 'Europe/Warsaw' });
const page = await ctx.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push('pageerror: ' + e.message));
page.on('console', (m) => { if (m.type() === 'error' && !/favicon|Failed to load resource.*404/.test(m.text())) errors.push('console: ' + m.text()); });
page.on('dialog', (d) => d.accept());

const results = [];
async function step(name, fn) {
  const t0 = Date.now();
  try { await fn(); results.push({ name, ok: true, ms: Date.now() - t0 }); console.log(`ok   ${name} (${Date.now() - t0} ms)`); }
  catch (e) { results.push({ name, ok: false, err: e.message }); console.log(`FAIL ${name}: ${e.message}`); await page.screenshot({ path: path.join(root, 'test-results', name.replace(/\W+/g, '_') + '.png') }).catch(() => {}); }
}
fs.mkdirSync(path.join(root, 'test-results'), { recursive: true });
const go = async (h) => { await page.evaluate((x) => { location.hash = x; }, h); await page.waitForFunction((x) => document.querySelector('#tabbar a.active') && location.hash === x, h); await page.waitForTimeout(250); };
const text = () => page.locator("#view").textContent();
const expectText = async (s) => { const tx = await text(); if (!tx.includes(s)) throw new Error(`brak tekstu „${s}”`); };

await step('start i pusty pulpit', async () => {
  await page.goto(base);
  // pierwsze uruchomienie: propozycja utworzenia konta – tu pomijamy (logowanie testowane osobno)
  await page.waitForSelector('#auth:not([hidden])');
  if (!(await page.locator('#authTitle').textContent()).includes('Utwórz konto')) throw new Error('brak ekranu tworzenia konta');
  await page.click('#authSkip');
  await page.waitForSelector('#tabbar a');
  await expectText('Brak losowań');
  if ((await page.locator('#tabbar a').count()) !== 5) throw new Error('5 zakładek');
});
await step('manifest i service worker', async () => {
  const m = await (await page.request.get(base + 'manifest.webmanifest')).json();
  if (m.display !== 'standalone' || !m.icons.some((i) => i.sizes === '512x512')) throw new Error('manifest');
  await page.waitForFunction(() => navigator.serviceWorker && navigator.serviceWorker.controller !== undefined, null, { timeout: 5000 });
  const reg = await page.evaluate(async () => !!(await navigator.serviceWorker.getRegistration()));
  if (!reg) throw new Error('brak rejestracji SW');
});
await step('wczytanie danych demonstracyjnych', async () => {
  await page.click('#demoBtn');
  await page.waitForFunction(() => window.__eji.S.draws.length > 900);
  await go('#/dashboard');
  await expectText('Ostatnie losowanie');
  await expectText('139');
});
await step('import CSV (z odrzuceniem błędnego wiersza)', async () => {
  const csv = 'date,draw_number,m1,m2,m3,m4,m5,e1,e2,jackpot,currency,source\n2026-12-09,1,1,2,3,4,5,1,2,,,test\n';
  const r = await page.evaluate(async (c) => { const { fromCSV, mergeDraws } = await import('./js/core/data.js'); return mergeDraws(window.__eji.S.draws, fromCSV(c)).rejected.length; }, csv);
  if (r !== 1) throw new Error('środa powinna zostać odrzucona');
});
await step('analiza: częstości, okna, liczby dodatkowe', async () => {
  await go('#/analysis');
  await expectText('χ²');
  await page.click('#wins button[data-w="50"]');
  await expectText('ostatnie 50');
  await page.click('#pool button[data-p="euro"]');
  await page.selectOption('#era', 'EJ-2014');
  await expectText('df 9');
});
await step('analiza: gorące/zimne z ostrzeżeniem', async () => { await page.click('#atabs button[data-k="hot"]'); await expectText('NIE zwiększa'); });
await step('analiza: mapa ciepła interaktywna', async () => {
  await page.click('#atabs button[data-k="co"]');
  await page.waitForSelector('#heat');
  // Mapa rysuje się asynchronicznie – klikamy ponownie, aż pojawi się opis pary (maks. ~5 s).
  let t = '';
  for (let i = 0; i < 20 && !/Para \d+–\d+/.test(t); i++) {
    const box = await page.locator('#heat').boundingBox();
    if (box) await page.mouse.click(box.x + box.width * 0.3, box.y + box.height * 0.6);
    await page.waitForTimeout(250);
    t = (await page.locator('#pick').textContent()) || '';
  }
  if (!/Para \d+–\d+/.test(t)) throw new Error('brak informacji o parze');
});
await step('analiza: struktura', async () => { await page.click('#atabs button[data-k="struct"]'); await expectText('parzyste/nieparzyste'); await expectText('127,5'); });
await step('analiza: testy losowości (worker)', async () => {
  await page.click('#atabs button[data-k="rand"]');
  await page.click('#rtBtn');
  await page.waitForFunction(() => document.querySelector('#rt')?.innerText.includes('testów'), null, { timeout: 60000 });
});
await step('generator: losowy 10 zestawów, unikalne', async () => {
  await go('#/generator');
  await page.locator('#cnt').fill('10');
  await page.click('#genBtn');
  const n = await page.locator('#genOut .card').count();
  if (n !== 10) throw new Error('oczekiwano 10 zestawów, jest ' + n);
  await expectText('1 : 139');
});
await step('generator: blokady i wykluczenia', async () => {
  await page.locator('details summary', { hasText: 'Zablokuj' }).click();
  await page.click('#ngMain button[data-n="7"]');
  await page.click('#ngMain button[data-n="1"]'); await page.click('#ngMain button[data-n="1"]');
  await page.click('#genBtn');
  const ok = await page.evaluate(() => window.__eji.S.genResults.every((r) => r.ticket.main.includes(7) && !r.ticket.main.includes(1)));
  if (!ok) throw new Error('blokady nie zadziałały');
});
await step('generator: strategia własna + porównanie modeli + ulubione', async () => {
  await page.click('#modes button[data-m="custom"]');
  await page.locator('#cEv0').fill('2'); await page.locator('#cEv1').fill('3');
  await page.click('#genBtn');
  const ok = await page.evaluate(() => window.__eji.S.genResults.every((r) => { const e = r.ticket.main.filter((x) => x % 2 === 0).length; return e >= 2 && e <= 3; }));
  if (!ok) throw new Error('filtr parzystości');
  await page.click('#cmpBtn');
  if ((await page.locator('#genOut .card').count()) !== 4) throw new Error('porównanie 4 trybów');
  await page.click('[data-fav="0"]');
  await page.waitForFunction(() => window.__eji.S.favorites.length === 1);
});
await step('moje zestawy: sprawdzenie z losowaniem, dodanie, usunięcie', async () => {
  await go('#/sets');
  await expectText('Sprawdź z ostatnim losowaniem');
  await page.click('#addFav');
  await page.locator('#fM').fill('1,2,3,4,5'); await page.locator('#fE').fill('1,12');
  await page.click('#fOk');
  await page.waitForFunction(() => window.__eji.S.favorites.length === 2);
  await page.click('[data-del="1"]');
  await page.waitForFunction(() => window.__eji.S.favorites.length === 1);
});
await step('AI Learning Center: cykl uczenia, prognozy, łańcuch', async () => {
  await go('#/learning');
  await expectText('Uruchom głęboką analizę');
  await page.click('#cycleBtn');
  await page.waitForFunction(() => window.__eji.S.learning?.cycles?.length >= 1 && !window.__eji.S.busy, null, { timeout: 180000 });
  await page.waitForTimeout(300);
  await expectText('nienaruszony');
  const s = await page.evaluate(() => ({ preds: window.__eji.S.learning.ledger.length, champ: window.__eji.S.learning.versions.find((v) => v.status === 'champion').family }));
  if (s.preds < 9) throw new Error('za mało prognoz: ' + s.preds);
  if (s.champ !== 'uniform') throw new Error('mistrz bez przewagi powinien być losowy');
});
await step('samouczenie po nowym losowaniu: ocena zapisanej prognozy', async () => {
  const r = await page.evaluate(async () => {
    const S = window.__eji.S, target = S.learning.ledger.at(-1).targetDay;
    const { makeDraw } = await import('./js/core/data.js');
    const { runCycle } = await import('./js/core/learning.js');
    const { rulesFor, drawInstant } = await import('./js/core/rules.js');
    const d = makeDraw({ date: target, main: [3, 11, 19, 28, 44], euro: [2, Math.min(9, rulesFor(target).euroMax)], source: 'test' });
    const after = new Date(drawInstant(target).getTime() + 3600e3);
    const s2 = runCycle(S.learning, [...S.draws, d], { newDraws: 1, now: after, config: { optimizationBudget: 3, familiesPerCycle: 1 } });
    return { evals: s2.evaluations.length, preds: S.learning.ledger.filter((x) => x.targetDay === target).length, champ: s2.versions.find((v) => v.status === 'champion').family };
  });
  if (r.evals !== r.preds) throw new Error(`ocenione ${r.evals} z ${r.preds}`);
  if (r.champ !== 'uniform') throw new Error('promocja bez dowodu');
});
await step('modele AI: lista, ograniczenia, przełącznik', async () => {
  await go('#/models');
  await expectText('Random Forest'); await expectText('Ograniczenia');
  const dis = await page.locator('[data-en="uniform-v1"]').isDisabled();
  if (!dis) throw new Error('model referencyjny powinien być zablokowany');
  const cb = page.locator('[data-en]:not([disabled])').first(), id = await cb.getAttribute('data-en');
  await cb.uncheck();
  await page.waitForFunction((x) => window.__eji.S.learning.versions.find((v) => v.id === x).enabled === false, id);
  await cb.check();
});
await step('historia: wyszukiwanie, braki, ręczne dodanie z walidacją, eksport', async () => {
  await go('#/history');
  await expectText('Braki w danych');
  await page.locator('#q').fill('2024'); await page.locator('#q').press('Enter'); await page.locator('#q').dispatchEvent('change');
  await page.waitForTimeout(200);
  await page.click('#addBtn');
  await page.locator('#dD').fill('2026-12-09'); await page.locator('#dM').fill('1,2,3,4,5'); await page.locator('#dE').fill('1,2');
  await page.click('#dOk');
  const err = await page.locator('#dErr').innerText();
  if (!err.includes('dzień tygodnia')) throw new Error('walidacja dnia tygodnia: ' + err);
  await page.keyboard.press('Escape');
  const [dl] = await Promise.all([page.waitForEvent('download'), page.click('#csvBtn')]);
  const csv = fs.readFileSync(await dl.path(), 'utf8');
  if (!csv.startsWith('date,draw_number')) throw new Error('CSV');
});
await step('backtesting walk-forward (worker)', async () => {
  await go('#/backtest');
  await page.locator('#bT').fill('60'); await page.locator('#bK').fill('3'); await page.locator('#bR').fill('30');
  await page.click('#btBtn');
  await page.waitForFunction(() => document.querySelector('#btOut')?.innerText.includes('Ranking'), null, { timeout: 120000 });
  await expectText('p Holma');
});
await step('Monte Carlo 10 000 (worker)', async () => {
  await go('#/montecarlo');
  await page.click('#mcN button[data-n="10000"]');
  await page.click('#mcBtn');
  await page.waitForFunction(() => document.querySelector('#mcOut')?.innerText.includes('χ²'), null, { timeout: 120000 });
});
await step('budżet: limit, zakład, ostrzeżenie', async () => {
  await go('#/budget');
  await page.locator('#lim').fill('20'); await page.locator('#lim').dispatchEvent('change');
  await page.click('#addBet'); await page.locator('#bL').fill('4'); await page.click('#bOk');
  await page.waitForTimeout(200);
  await expectText('Przekroczono miesięczny limit');
  const tx = await text();
  if (/odrob|odzyska/i.test(tx)) throw new Error('niedozwolona zachęta');
});
await step('ustawienia: język EN, motyw, kopia zapasowa', async () => {
  await go('#/settings');
  await page.selectOption('#sTheme', 'light');
  await page.waitForFunction(() => document.documentElement.dataset.theme === 'light', null, { timeout: 5000 });
  const [dl] = await Promise.all([page.waitForEvent('download'), page.click('#bkExp')]);
  const bk = JSON.parse(fs.readFileSync(await dl.path(), 'utf8'));
  if (bk.format !== 'eurojackpot-intelligence/backup' || !bk.data.draws?.length) throw new Error('kopia');
  await page.selectOption('#sLang', 'en');
  await page.waitForTimeout(200);
  if (!(await page.locator('#tabbar').innerText()).includes('Dashboard')) throw new Error('EN');
  await page.selectOption('#sLang', 'pl');
});
await step('trwałość danych po przeładowaniu', async () => {
  await page.reload(); await page.waitForSelector('#tabbar a');
  await page.waitForFunction(() => window.__eji?.S.draws.length > 900 && window.__eji.S.favorites.length === 1 && window.__eji.S.bets.length === 1);
});
await step('tryb offline (service worker)', async () => {
  await page.waitForTimeout(500);
  await ctx.setOffline(true);
  await page.reload(); await page.waitForSelector('#tabbar a', { timeout: 10000 });
  await go('#/generator'); await page.click('#genBtn');
  if ((await page.locator('#genOut .card').count()) < 1) throw new Error('generator offline');
  await ctx.setOffline(false);
});
await step('logowanie: konto, szyfrowanie danych, błędne i poprawne hasło, wyłączenie', async () => {
  await go('#/settings');
  await page.click('#aOn');
  await page.waitForSelector('#auth:not([hidden])');
  await page.fill('#authLogin', 'TheRock'); await page.fill('#authPass', 'krotkie'); await page.fill('#authPass2', 'krotkie');
  await page.click('#authSubmit');
  if (!/co najmniej 8/.test(await page.locator('#authMsg').textContent())) throw new Error('brak walidacji długości hasła');
  await page.fill('#authPass', 'Tajne-Haslo-1'); await page.fill('#authPass2', 'Tajne-Haslo-1');
  await page.click('#authSubmit');
  await page.waitForSelector('#auth', { state: 'hidden', timeout: 15000 });
  await page.waitForFunction(() => /Zalogowano jako/.test(document.querySelector('#authCard')?.textContent || ''));
  const raw = await page.evaluate(() => new Promise((res) => { const r = indexedDB.open('eji'); r.onsuccess = () => { const g = r.result.transaction('kv').objectStore('kv').get('bets'); g.onsuccess = () => res({ enc: g.result?.__enc === 1, plain: JSON.stringify(g.result || '').includes('note') }); }; }));
  if (!raw.enc) throw new Error('dane nie są zaszyfrowane');
  await page.reload();
  await page.waitForSelector('#auth:not([hidden])');
  if (!(await page.locator('#authTitle').textContent()).includes('Logowanie')) throw new Error('brak ekranu logowania');
  await page.fill('#authLogin', 'therock'); await page.fill('#authPass', 'zle-haslo-123'); await page.click('#authSubmit');
  await page.waitForFunction(() => /Nieprawidłowy/.test(document.querySelector('#authMsg').textContent), null, { timeout: 15000 });
  await page.fill('#authPass', 'Tajne-Haslo-1'); await page.click('#authSubmit');
  await page.waitForSelector('#auth', { state: 'hidden', timeout: 15000 });
  await page.waitForFunction(() => window.__eji?.S.draws.length > 900 && window.__eji.S.bets.length === 1 && window.__eji.S.favorites.length === 1);
  await go('#/settings');
  await page.click('#aOff'); await page.click('#dialog button[value="yes"]');
  await page.waitForFunction(() => /Włącz logowanie/.test(document.querySelector('#authCard')?.textContent || ''));
  await page.reload(); await page.waitForSelector('#tabbar a');
  if (await page.locator('#auth').isVisible()) throw new Error('logowanie nadal wymagane po wyłączeniu');
  await page.waitForFunction(() => window.__eji?.S.bets.length === 1);
});
await step('prawdziwe dane z pliku wyników (bez klucza)', async () => {
  const file = JSON.parse(fs.readFileSync(path.join(root, 'data/draws.json'), 'utf8'));
  if (!file.draws.length) return; // repozytorium bez danych – nic do sprawdzenia
  realData = true;
  const ctx2 = await browser.newContext({ ...devices['iPhone 13'], locale: 'pl-PL', timezoneId: 'Europe/Warsaw' });
  const p2 = await ctx2.newPage();
  p2.on('pageerror', (e) => errors.push('pageerror(2): ' + e.message));
  await p2.goto(base);
  await p2.waitForSelector('#auth:not([hidden])'); await p2.click('#authSkip');
  await p2.waitForSelector('#tabbar a');
  await p2.waitForFunction((n) => window.__eji?.S.draws.length === n, file.draws.length, { timeout: 20000 });
  const synthetic = await p2.evaluate(() => window.__eji.S.draws.filter((d) => /SYNTETYCZNE/.test(d.source || '')).length);
  if (synthetic) throw new Error('dane syntetyczne w prawdziwym pliku');
  const tx = await p2.locator('#view').textContent();
  if (/Brak losowań/.test(tx)) throw new Error('pulpit pusty mimo danych');
  await ctx2.close(); realData = false;
});
await step('brak błędów JavaScript w konsoli', async () => { if (errors.length) throw new Error(errors.slice(0, 5).join(' | ')); });

await browser.close(); server.close();
const failed = results.filter((r) => !r.ok);
fs.writeFileSync(path.join(root, 'test-results', 'e2e.json'), JSON.stringify(results, null, 1));
console.log(`\n${results.length - failed.length}/${results.length} testów funkcjonalnych zaliczonych`);
process.exit(failed.length ? 1 : 0);

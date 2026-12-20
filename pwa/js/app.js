// EuroJackpot Intelligence – PWA. Ten sam silnik co w aplikacji iOS (port EJCore), działa offline na iPhonie.
import * as store from './store.js';
import * as auth from './auth.js';
import { t, setLang, getLang } from './i18n.js';
import { bars, lines, heatmap } from './charts.js';
import { CURRENT, RULES, rulesFor, combinations, anyPrizeProbability, nextDrawDay, tiers, tierOf } from './core/rules.js';
import { mergeDraws, missingDraws, toCSV, toJSON, fromCSV, fromJSON, makeDraw, validateDraw, fetchLottoHistory, DEFAULT_API, migrateTemplate } from './core/data.js';
import { frequencyMain, frequencyEuro, hotCold, cooccurrence, structure, WINDOWS } from './core/stats.js';
import { FAMILIES, DEFAULTS, makeModel, fingerprint } from './core/models.js';
import { generate, MODES, DEFAULT_CUSTOM } from './core/generator.js';
import { newState, champion, learningSummary, setEnabled, prospectiveStats } from './core/learning.js';
import { verifyChain } from './core/ledger.js';
import { summarizeBudget, DEFAULT_COST_PER_LINE } from './core/budget.js';

export const APP_VERSION = '1.0.0';
const S = { draws: [], learning: null, settings: {}, favorites: [], bets: [], wins: [], serverMeta: null, busy: null, lastBacktest: null, lastMC: null, randomness: null, genResults: [], genSel: { main: {}, euro: {} } };
const DEFAULT_SETTINGS = { lang: 'pl', theme: 'system', faceId: false, credId: null, autoLearn: true, apiKey: '', apiBase: DEFAULT_API.baseURL, apiTemplate: DEFAULT_API.template, monthlyLimit: 200, costPerLine: DEFAULT_COST_PER_LINE, lastSync: null };

// ---------- narzędzia UI ----------
const $ = (sel, root = document) => root.querySelector(sel);
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const nf = (x, d = 2) => (x === null || x === undefined || Number.isNaN(x) ? '–' : Number(x).toLocaleString(getLang() === 'en' ? 'en-GB' : 'pl-PL', { minimumFractionDigits: d, maximumFractionDigits: d }));
const pct = (x, d = 2) => (x === null || x === undefined ? '–' : nf(x * 100, d) + '%');
const pfmt = (p) => (p < 0.0001 ? '<0,0001' : nf(p, 4));
const money = (x) => nf(x, 2) + ' zł';
const dateFmt = (iso) => (iso ? new Date(iso.length === 10 ? iso + 'T12:00:00Z' : iso).toLocaleDateString(getLang() === 'en' ? 'en-GB' : 'pl-PL', { day: '2-digit', month: '2-digit', year: 'numeric' }) : '–');
const dtFmt = (iso) => (iso ? new Date(iso).toLocaleString(getLang() === 'en' ? 'en-GB' : 'pl-PL', { dateStyle: 'short', timeStyle: 'short' }) : '–');
const ball = (n, euro = false, cls = '') => `<span class="ball ${euro ? 'euro' : ''} ${cls}">${n}</span>`;
const ticketHTML = (tk, hit = null, sm = false) => `<div class="balls">${tk.main.map((n) => ball(n, false, `${sm ? 'sm' : ''} ${hit && hit.main.includes(n) ? 'hit' : ''}`)).join('')}${tk.euro.map((n) => ball(n, true, `${sm ? 'sm' : ''} ${hit && hit.euro.includes(n) ? 'hit' : ''}`)).join('')}</div>`;
const statusLabel = (s) => ({ champion: t('mistrz'), active: t('aktywny'), challenger: t('challenger'), retired: t('wycofany') }[s] || s);
export function toast(msg, ms = 2600) { const el = $('#toast'); el.textContent = msg; el.hidden = false; clearTimeout(toast.t); toast.t = setTimeout(() => { el.hidden = true; }, ms); }
function download(name, text, type = 'text/plain') {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([text], { type }));
  a.download = name; document.body.appendChild(a); a.click();
  setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1000);
}
function pickFile(accept) {
  return new Promise((resolve) => {
    const i = document.createElement('input'); i.type = 'file'; i.accept = accept;
    i.onchange = () => resolve(i.files[0] || null); i.click();
  });
}
function confirmDialog(msg) {
  return new Promise((resolve) => {
    const d = $('#dialog');
    $('#dialogBody').innerHTML = `<p>${esc(msg)}</p><div class="row" style="justify-content:flex-end"><button class="btn" value="no">${t('Anuluj')}</button><button class="btn danger" value="yes">OK</button></div>`;
    d.onclose = () => resolve(d.returnValue === 'yes');
    d.showModal();
  });
}
const disclaimer = () => `<p class="disclaimer">${t('Losowania Eurojackpot są niezależne. Żadna aplikacja nie zwiększa szansy wygranej – każdy zestaw ma identyczne prawdopodobieństwo.')}</p>`;

// ---------- Web Worker ----------
let worker = null, taskId = 0;
const pending = new Map();
function runTask(type, payload, onProgress) {
  if (!worker) {
    worker = new Worker(new URL('./worker.js', import.meta.url), { type: 'module' });
    worker.onmessage = (ev) => {
      const { id, progress, label, result, error } = ev.data, p = pending.get(id);
      if (!p) return;
      if (progress !== undefined) { p.onProgress?.(progress, label); return; }
      pending.delete(id);
      error ? p.reject(new Error(error)) : p.resolve(result);
    };
  }
  const id = ++taskId;
  return new Promise((resolve, reject) => { pending.set(id, { resolve, reject, onProgress }); worker.postMessage({ id, type, payload }); });
}
function cancelTask() { worker?.postMessage({ type: 'cancel' }); }
function busyUI(label) {
  return `<div class="card" id="busy"><div class="row spread"><b id="busyLabel">${esc(label)}</b><button class="btn sm" id="cancelBtn">${t('Przerwij')}</button></div><div class="progress" style="margin-top:8px"><div id="busyBar"></div></div></div>`;
}
function bindBusy() {
  $('#cancelBtn')?.addEventListener('click', cancelTask);
  return (p, label) => { const b = $('#busyBar'); if (b) b.style.width = Math.round(p * 100) + '%'; if (label && $('#busyLabel')) $('#busyLabel').textContent = label; };
}

// ---------- dane: zapis, synchronizacja ----------
const save = (k) => store.set(k, S[k]);
async function saveSettings() { await store.set('settings', S.settings); }
function applySettings() {
  setLang(S.settings.lang);
  if (S.settings.theme === 'system') delete document.documentElement.dataset.theme; else document.documentElement.dataset.theme = S.settings.theme;
}
function badge() {
  const b = $('#syncBadge');
  b.textContent = navigator.onLine ? (S.draws.length ? `${S.draws.length} · ${dateFmt(S.draws.at(-1).date)}` : t('Brak danych')) : t('offline');
}

const isSynthetic = (d) => /SYNTETYCZNE/.test(d.source || '');
async function applyIncoming(incoming, label) {
  // prawdziwe wyniki zastępują dane demonstracyjne (inaczej powstałyby fałszywe konflikty)
  if (incoming.some((d) => !isSynthetic(d)) && S.draws.some(isSynthetic)) { S.draws = S.draws.filter((d) => !isSynthetic(d)); S.learning = null; await store.del('learning'); }
  const r = mergeDraws(S.draws, incoming);
  const added = r.inserted;
  S.draws = r.draws; await save('draws');
  if (r.conflicts.length) { S.conflicts = r.conflicts; await store.set('conflicts', r.conflicts); }
  badge();
  if (label) toast(t('Zaimportowano {n}, odrzucono {r}, konflikty {c}', { n: added, r: r.rejected.length, c: r.conflicts.length }));
  return r;
}

/** Wyniki opublikowane w repozytorium (aktualizowane po każdym losowaniu przez GitHub Actions). */
async function syncBundled() {
  const res = await fetch('data/draws.json', { cache: 'no-cache' });
  if (!res.ok) throw new Error('HTTP ' + res.status);
  const obj = await res.json();
  const r = await applyIncoming(fromJSON(JSON.stringify(obj)));
  S.serverMeta = { updatedAt: obj.updatedAt || null, source: obj.source || null, count: (obj.draws || []).length };
  // stan uczenia z chmury: przyjmowany, gdy zawiera więcej cykli niż lokalny (łańcuch prognoz jest tylko dopisywany)
  try {
    const ls = await fetch('data/learning-state.json', { cache: 'no-cache' });
    if (ls.ok) {
      const remote = await ls.json();
      if (remote && remote.versions && (!S.learning || remote.cycles.length > S.learning.cycles.length) && verifyChain(remote.ledger).length === 0) {
        remote.origin = 'cloud'; S.learning = remote; await save('learning');
      }
    }
  } catch { /* brak stanu w chmurze – uczenie lokalne */ }
  return r;
}
async function syncApi() {
  // Prawdziwe dane bez luk → szybkie last-results-per-game; brak danych → pełna historia stronami (by-gametype).
  const real = S.draws.filter((d) => !isSynthetic(d));
  const gaps = real.length ? missingDraws(real) : [];
  const draws = await fetchLottoHistory({ apiKey: S.settings.apiKey, baseURL: S.settings.apiBase, template: S.settings.apiTemplate,
    stopAt: gaps.length ? null : real.at(-1)?.date || null });
  return applyIncoming(draws);
}
async function sync(manual = false) {
  let r = null, err = null;
  try { r = await syncBundled(); } catch (e) { err = e; }
  if (S.settings.apiKey) { try { const r2 = await syncApi(); r = r ? { ...r, inserted: r.inserted + r2.inserted } : r2; err = null; } catch (e) { err = err || e; } }
  S.settings.lastSync = new Date().toISOString(); await saveSettings();
  if (r && manual) toast(r.inserted ? t('Zaktualizowano: {n} nowych losowań', { n: r.inserted }) : t('Brak nowych losowań'));
  else if (!r && manual && err) toast(t('Błąd aktualizacji') + ': ' + err.message, 5000);
  if (r && r.inserted > 0) await autoLearn(r.inserted);
  return r;
}
/** Uczenie po nowych losowaniach: lokalnie, jeśli stan nie pochodzi z chmury (tam uczenie wykonuje GitHub Actions). */
async function autoLearn(newDraws) {
  if (!S.settings.autoLearn || S.learning?.origin === 'cloud' || S.draws.length < 50 || S.busy) return;
  S.busy = 'learning';
  try {
    S.learning = await runTask('learning', { state: S.learning || newState(), draws: S.draws, newDraws, trigger: 'auto-lokalnie' });
    await save('learning');
  } catch (e) { console.warn(e); } finally { S.busy = null; }
}

// ---------- widoki ----------
const ICONS = {
  home: '<path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
  chart: '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
  dice: '<rect x="3" y="3" width="18" height="18" rx="4"/><circle cx="8.5" cy="8.5" r="1.3"/><circle cx="15.5" cy="15.5" r="1.3"/><circle cx="15.5" cy="8.5" r="1.3"/><circle cx="8.5" cy="15.5" r="1.3"/>',
  brain: '<path d="M9 4a3 3 0 0 0-3 3 3 3 0 0 0-2 5 3 3 0 0 0 2 5 3 3 0 0 0 6 1V5a2 2 0 0 0-3-1zM15 4a3 3 0 0 1 3 3 3 3 0 0 1 2 5 3 3 0 0 1-2 5 3 3 0 0 1-6 1"/>',
  more: '<circle cx="5" cy="12" r="1.6"/><circle cx="12" cy="12" r="1.6"/><circle cx="19" cy="12" r="1.6"/>',
};
const TABS = [['dashboard', 'Pulpit', 'home'], ['analysis', 'Analiza', 'chart'], ['generator', 'Generator', 'dice'], ['learning', 'AI Center', 'brain'], ['more', 'Więcej', 'more']];
const TITLES = { dashboard: 'Pulpit', analysis: 'Analiza', generator: 'Generator', learning: 'AI Learning Center', more: 'Więcej', models: 'Modele AI', history: 'Historia losowań', sets: 'Moje zestawy', backtest: 'Backtesting', montecarlo: 'Monte Carlo', budget: 'Budżet', settings: 'Ustawienia' };
function renderTabs(active) {
  $('#tabbar').innerHTML = TABS.map(([id, label, icon]) => `<a href="#/${id}" data-tab="${id}" class="${active === id || (id === 'more' && !TABS.some((x) => x[0] === active)) ? 'active' : ''}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${ICONS[icon]}</svg>${t(label)}</a>`).join('');
}

const VIEWS = {};
let currentView = null;
/** Ponowne narysowanie widoku tylko wtedy, gdy użytkownik nadal go ogląda (ochrona przed wyścigiem po operacjach asynchronicznych). */
function refresh(name) { if (currentView === name) VIEWS[name]($('#view')); }
async function route() {
  const name = (location.hash.replace(/^#\//, '') || 'dashboard').split('?')[0];
  const view = VIEWS[name] ? name : 'dashboard';
  currentView = view;
  $('#title').textContent = t(TITLES[view]);
  renderTabs(view);
  const root = $('#view');
  root.innerHTML = '';
  await VIEWS[view](root);
  root.focus({ preventScroll: true });
  window.scrollTo(0, 0);
}

// ---- Pulpit ----
VIEWS.dashboard = (root) => {
  const last = S.draws.at(-1), next = nextDrawDay(), ls = S.learning ? learningSummary(S.learning) : null;
  const ch = S.learning ? champion(S.learning) : null;
  root.innerHTML = `
    ${S.draws.some(isSynthetic) ? `<div class="verdict warn"><b>Dane SYNTETYCZNE (demo)</b> – wygenerowane losowo do wypróbowania aplikacji, to nie są prawdziwe wyniki. Zostaną zastąpione po pierwszej aktualizacji z prawdziwych danych.</div>` : ''}
    ${!S.draws.length ? `<div class="card"><p>${t('Brak losowań. Zaktualizuj wyniki albo zaimportuj plik CSV/JSON.')}</p><div class="row"><button class="btn primary" id="syncBtn">${t('Aktualizuj wyniki')}</button><button class="btn" id="impBtn">${t('Importuj CSV/JSON')}</button></div><p class="small muted" style="margin-top:10px"><button class="btn sm" id="demoBtn">${t('Wczytaj przykładowe dane SYNTETYCZNE')}</button> (tylko do wypróbowania funkcji – to nie są prawdziwe wyniki)</p></div>` : ''}
    ${last ? `<div class="card"><div class="row spread"><h2>${t('Ostatnie losowanie')}</h2><span class="muted small">${dateFmt(last.date)}${last.number ? ' · nr ' + last.number : ''}</span></div>${ticketHTML(last)}
      <div class="row spread small muted" style="margin-top:8px"><span>${t('Źródło')}: ${esc(last.source)}</span>${last.jackpot ? `<span>${t('Kumulacja')}: ${nf(last.jackpot, 0)} ${esc(last.currency || '')}</span>` : ''}</div></div>` : ''}
    <div class="grid">
      <div class="tile"><div class="l">${t('Najbliższe losowanie')}</div><div class="v">${dateFmt(next)}</div><div class="l">21:00 (Helsinki)</div></div>
      <div class="tile"><div class="l">${t('Losowań w bazie')}</div><div class="v">${S.draws.length}</div><div class="l">${S.draws.length ? dateFmt(S.draws[0].date) + ' – ' + dateFmt(last.date) : ''}</div></div>
      <div class="tile"><div class="l">${t('Szansa na główną wygraną')}</div><div class="v">1 : ${combinations(CURRENT).toLocaleString('pl-PL')}</div></div>
      <div class="tile"><div class="l">${t('Szansa na dowolną wygraną')}</div><div class="v">1 : ${nf(1 / anyPrizeProbability(), 1)}</div></div>
      <div class="tile"><div class="l">${t('Aktualny mistrz')}</div><div class="v" style="font-size:16px">${ch ? esc(FAMILIES[ch.family].name) : 'Uniform Random'}</div><div class="l">${ls ? t('Cykle uczenia') + ': ' + ls.cycles : ''}</div></div>
      <div class="tile"><div class="l">${t('Ostatnia aktualizacja')}</div><div class="v" style="font-size:15px">${dtFmt(S.settings.lastSync)}</div></div>
    </div>
    <div class="card" style="margin-top:12px"><h2>${t('Werdykt naukowy')}</h2>
      <div class="verdict ${ls?.anyEdge ? 'warn' : ''}">${esc(ls?.verdict || t('Żaden model nie wykazał przewagi nad losowym wyborem liczb. Domyślną metodą jest generator losowy.'))}</div>
      <p class="small muted">${t('Domyślna metoda generatora: losowa, dopóki model nie wykaże istotnej przewagi prospektywnej.')}</p>
      ${S.draws.length ? `<div class="row"><button class="btn" id="syncBtn2">${t('Aktualizuj wyniki')}</button><a class="btn" href="#/generator">${t('Generator')}</a></div>` : ''}
      ${disclaimer()}</div>`;
  const doSync = async () => { await sync(true); route(); };
  $('#syncBtn')?.addEventListener('click', doSync);
  $('#syncBtn2')?.addEventListener('click', doSync);
  $('#impBtn')?.addEventListener('click', () => importFile().then(route));
  $('#demoBtn')?.addEventListener('click', async () => { const m = await import('./demo.js'); await applyIncoming(m.syntheticDraws()); toast('Wczytano dane syntetyczne'); route(); });
};

async function importFile() {
  const f = await pickFile('.csv,.json,text/csv,application/json');
  if (!f) return;
  const text = await f.text();
  const incoming = f.name.endsWith('.json') || text.trim().startsWith('{') || text.trim().startsWith('[') ? fromJSON(text) : fromCSV(text);
  await applyIncoming(incoming, true);
}

// ---- Analiza ----
VIEWS.analysis = (root) => {
  if (!S.draws.length) { root.innerHTML = `<div class="card">${t('Brak losowań. Zaktualizuj wyniki albo zaimportuj plik CSV/JSON.')}</div>`; return; }
  const st = S.analysis || (S.analysis = { tab: 'freq', win: null, pool: 'main', era: CURRENT.id, hcw: 25 });
  root.innerHTML = `<div class="seg" id="atabs" style="margin-bottom:12px">${[['freq', 'Częstości'], ['hot', 'Gorące / zimne'], ['co', 'Współwystępowanie'], ['struct', 'Struktura'], ['rand', 'Losowość']].map(([k, l]) => `<button data-k="${k}" class="${st.tab === k ? 'on' : ''}">${t(l)}</button>`).join('')}</div><div id="apanel"></div>`;
  root.querySelectorAll('#atabs button').forEach((b) => b.onclick = () => { st.tab = b.dataset.k; refresh('analysis'); });
  const panel = $('#apanel');
  const era = RULES.find((r) => r.id === st.era) || CURRENT;
  if (st.tab === 'freq') {
    const f = st.pool === 'main' ? frequencyMain(S.draws, st.win) : frequencyEuro(S.draws, era, st.win);
    const nums = f.numbers;
    panel.innerHTML = `<div class="card">
      <div class="row"><div class="seg" id="pool"><button data-p="main" class="${st.pool === 'main' ? 'on' : ''}">${t('Liczby główne')}</button><button data-p="euro" class="${st.pool === 'euro' ? 'on' : ''}">${t('Liczby dodatkowe')}</button></div>
      ${st.pool === 'euro' ? `<select id="era" style="width:auto">${RULES.map((r) => `<option value="${r.id}" ${r.id === era.id ? 'selected' : ''}>${esc(r.name)}</option>`).join('')}</select>` : ''}</div>
      <div class="seg" id="wins" style="margin-top:8px">${WINDOWS.map((w) => `<button data-w="${w ?? ''}" class="${st.win === w ? 'on' : ''}">${w ?? '∞'}</button>`).join('')}</div>
      <p class="small muted">${t('Okno')}: ${st.win ? t('ostatnie {n}', { n: st.win }) : t('cała historia')} · n = ${f.drawCount} · χ² = ${nf(f.chiSquare, 1)} (df ${f.df}) · ${t('wartość p')} = ${pfmt(f.pValue)}</p>
      ${bars(nums.map((x) => x.rate), { labels: nums.map((x) => x.number), expected: f.numbers[0]?.theoretical, lo: nums.map((x) => x.ci.lower), hi: nums.map((x) => x.ci.upper), title: 'częstości' })}
      <p class="small muted">Słupki: częstość względna z 95% przedziałem Wilsona; linia: wartość teoretyczna. Chi² z korektą (K−1)/(K−k) dla losowania bez zwracania.${st.pool === 'euro' ? ' Liczby dodatkowe porównywane wyłącznie w obrębie jednego okresu zasad.' : ''}</p>
      <div class="row" style="align-items:flex-start;gap:16px"><div><h3>${t('Najczęstsze')}</h3>${[...nums].sort((a, b) => b.count - a.count).slice(0, 5).map((x) => `${ball(x.number, st.pool === 'euro', 'sm')} ${x.count}`).join('<br>')}</div>
      <div><h3>${t('Najrzadsze')}</h3>${[...nums].sort((a, b) => a.count - b.count).slice(0, 5).map((x) => `${ball(x.number, st.pool === 'euro', 'sm')} ${x.count}`).join('<br>')}</div></div></div>`;
    panel.querySelectorAll('#pool button').forEach((b) => b.onclick = () => { st.pool = b.dataset.p; refresh('analysis'); });
    panel.querySelectorAll('#wins button').forEach((b) => b.onclick = () => { st.win = b.dataset.w ? +b.dataset.w : null; refresh('analysis'); });
    $('#era')?.addEventListener('change', (e) => { st.era = e.target.value; refresh('analysis'); });
  } else if (st.tab === 'hot') {
    const sets = st.pool === 'main' ? S.draws.map((d) => d.main) : S.draws.filter((d) => d.ruleSetId === CURRENT.id).map((d) => d.euro);
    const hc = hotCold(sets, st.pool === 'main' ? 50 : CURRENT.euroMax, st.pool === 'main' ? 5 : 2, st.hcw);
    const row = (e) => `<tr><td>${ball(e.number, st.pool === 'euro', 'sm')}</td><td>${e.recentCount} / ${nf(e.recentExpected, 1)}</td><td>${nf(e.z, 2)}</td><td>${e.since ?? '–'}</td><td>${e.meanGap ? nf(e.meanGap, 1) : '–'}</td></tr>`;
    const head = `<tr><th></th><th>${t('Trafienia')}</th><th>${t('Odchylenie (z)')}</th><th>${t('Od ostatniego')}</th><th>${t('Średnia luka')}</th></tr>`;
    panel.innerHTML = `<div class="verdict warn">${esc(hc.note)}</div><div class="card">
      <div class="row"><div class="seg" id="pool"><button data-p="main" class="${st.pool === 'main' ? 'on' : ''}">${t('Liczby główne')}</button><button data-p="euro" class="${st.pool === 'euro' ? 'on' : ''}">${t('Liczby dodatkowe')}</button></div>
      <div class="seg" id="hcw">${[10, 25, 50, 100].map((w) => `<button data-w="${w}" class="${st.hcw === w ? 'on' : ''}">${w}</button>`).join('')}</div></div>
      <p class="small muted">Czy różnice w oknie są większe niż losowe? χ² ${t('wartość p')} = ${pfmt(hc.windowPValue)}. Oczekiwana luka między wystąpieniami: ${nf(hc.entries[0].expectedGap, 1)} losowań.</p>
      <h3>Gorące (najwyższe z)</h3><div class="scroll"><table>${head}${hc.hot.slice(0, 8).map(row).join('')}</table></div>
      <h3>Zimne (najniższe z)</h3><div class="scroll"><table>${head}${hc.cold.slice(0, 8).map(row).join('')}</table></div>
      <h3>${t('Najdłużej niewylosowane')}</h3><div class="scroll"><table>${head}${hc.overdue.slice(0, 8).map(row).join('')}</table></div></div>`;
    panel.querySelectorAll('#pool button').forEach((b) => b.onclick = () => { st.pool = b.dataset.p; refresh('analysis'); });
    panel.querySelectorAll('#hcw button').forEach((b) => b.onclick = () => { st.hcw = +b.dataset.w; refresh('analysis'); });
  } else if (st.tab === 'co') {
    const co = cooccurrence(S.draws, st.win);
    panel.innerHTML = `<div class="card"><div class="seg" id="wins">${WINDOWS.map((w) => `<button data-w="${w ?? ''}" class="${st.win === w ? 'on' : ''}">${w ?? '∞'}</button>`).join('')}</div>
      <p class="small muted">${t('Dotknij komórki, aby zobaczyć parę.')} Złoty: częściej niż oczekiwano (${nf(co.expectedPair, 2)}), niebieski: rzadziej. ${co.significantPairs} ${t('istotnych par po korekcie FDR')} (z 1225).</p>
      <canvas id="heat" class="heat" aria-label="mapa ciepła par"></canvas><p id="pick" class="small" style="min-height:1.4em"></p>
      <h3>${t('Najczęstsze pary')}</h3><div class="scroll"><table><tr><th>Para</th><th>n</th><th>${t('oczekiwane')}</th><th>lift</th><th>q (BH)</th></tr>${co.topPairs.slice(0, 10).map((p) => `<tr><td>${p.a}–${p.b}</td><td>${p.count}</td><td>${nf(p.expected, 1)}</td><td>${nf(p.lift, 2)}</td><td>${pfmt(p.q)}</td></tr>`).join('')}</table></div>
      <h3>${t('Najczęstsze trójki')}</h3><p class="small">${co.topTriples.slice(0, 8).map((x) => `${x.numbers.join('-')} (${x.count})`).join(', ')} · ${t('oczekiwane')} ${nf(co.expectedTriple, 3)}</p>
      <h3>${t('Pary liczb dodatkowych')} (${esc(CURRENT.name)})</h3><p class="small">${co.euroPairs.slice(0, 8).map((p) => `${p.a}–${p.b}: ${p.count}`).join(', ')} · ${t('oczekiwane')} ${nf(co.euroPairs[0]?.expected, 1)}</p>
      <p class="small muted">Powtórzone pełne kombinacje 5 liczb: ${co.repeatedCombinations.length ? esc(co.repeatedCombinations.join(', ')) : 'brak'}.</p></div>`;
    panel.querySelectorAll('#wins button').forEach((b) => b.onclick = () => { st.win = b.dataset.w ? +b.dataset.w : null; refresh('analysis'); });
    requestAnimationFrame(() => heatmap($('#heat'), co.matrix, co.expectedPair, (a, b, c) => { $('#pick').textContent = `Para ${a}–${b}: ${c} razy (oczekiwane ${nf(co.expectedPair, 1)})`; }));
  } else if (st.tab === 'struct') {
    const s = structure(S.draws);
    const block = (c) => `<h3>${esc(c.name)} · χ² ${nf(c.chiSquare, 2)}, p = ${pfmt(c.pValue)}</h3>${bars(c.observed, { labels: c.categories, title: c.name })}<p class="small muted">${t('oczekiwane')}: ${c.probabilities.map((p) => nf(p * c.observed.reduce((a, b) => a + b, 0), 1)).join(' · ')}</p>`;
    panel.innerHTML = `<div class="card"><div class="kv"><div>${t('Średnia suma')}</div><div>${nf(s.meanSum, 2)} (${t('Teoretyczna')} 127,5 ± ${nf(s.theoreticalSumSD, 1)})</div><div>Średni odstęp</div><div>${nf(s.meanSpacing, 2)} (${t('Teoretyczna')} ${nf(s.theoreticalMeanSpacing, 2)})</div></div>
      ${s.all.map(block).join('')}</div>`;
  } else if (st.tab === 'rand') {
    const r = S.randomness;
    panel.innerHTML = `<div class="card"><p class="small muted">Chi² jednorodności (okna i okresy zasad), test serii dla każdej liczby, Ljung–Box (autokorelacja sum i wskaźników), zgodność struktury. Korekty: Holm, Benjamini–Hochberg, Bonferroni.</p>
      <button class="btn primary" id="rtBtn">${t('Uruchom testy losowości')}</button><div id="rt"></div></div>`;
    const show = (r) => {
      $('#rt').innerHTML = `<div class="verdict ${r.anomalies.length ? 'warn' : 'ok'}" style="margin-top:12px">${esc(r.conclusion)}</div>
        <div class="scroll"><table><tr><th>${t('Testy')}</th><th>stat.</th><th>p</th><th>${t('p Holma')}</th><th>q</th></tr>${[...r.tests].sort((a, b) => a.p - b.p).slice(0, 40).map((x) => `<tr><td>${esc(x.name)}</td><td>${nf(x.statistic, 2)}</td><td>${pfmt(x.p)}</td><td>${pfmt(x.holm)}</td><td>${pfmt(x.bh)}</td></tr>`).join('')}</table></div>
        <p class="small muted">Pokazano 40 testów o najniższym p z ${r.tests.length}. Oczekiwana liczba fałszywych alarmów bez korekty: ${nf(r.expectedFP, 1)}.</p>`;
    };
    if (r && r.drawCount === S.draws.length) show(r);
    $('#rtBtn').onclick = async () => { $('#rt').innerHTML = t('Obliczanie…'); S.randomness = await runTask('randomness', { draws: S.draws }); show(S.randomness); };
  }
};

// ---- Generator ----
VIEWS.generator = (root) => {
  const g = S.gen || (S.gen = { mode: 'random', count: 5, custom: structuredClone(DEFAULT_CUSTOM) });
  const sel = S.genSel;
  const chosen = (kind, st) => new Set(Object.entries(sel[kind]).filter(([, v]) => v === st).map(([k]) => +k));
  const ch = S.learning ? champion(S.learning) : null;
  root.innerHTML = `<div class="card"><label class="f">${t('Tryb')}</label><div class="seg" id="modes">${Object.entries(MODES).map(([k, l]) => `<button data-m="${k}" class="${g.mode === k ? 'on' : ''}">${l}</button>`).join('')}</div>
    <p class="small muted">${g.mode === 'statistical' ? `Model: ${esc(ch && ch.family !== 'uniform' ? FAMILIES[ch.family].name + ' (mistrz)' : 'Bayesian (Beta-Binomial EB)')}` : g.mode === 'random' ? 'Zalecany: każda kombinacja ma tę samą szansę.' : ''}</p>
    <label class="f">${t('Liczba zestawów')}: <b id="cntV">${g.count}</b><input type="range" id="cnt" min="1" max="10" value="${g.count}"></label>
    ${g.mode === 'custom' ? `<details open><summary>${t('Strategia własna')}</summary>
      <label class="f">${t('Model bazowy')}<select id="cBase">${['uniform', 'frequency', 'ewma', 'bayesian', 'cooccurrence'].map((f) => `<option value="${f}" ${g.custom.base.family === f ? 'selected' : ''}>${FAMILIES[f].name}</option>`).join('')}</select></label>
      <div class="row"><label class="f">${t('Parzyste')} min<input type="number" id="cEv0" min="0" max="5" value="${g.custom.even[0]}"></label><label class="f">max<input type="number" id="cEv1" min="0" max="5" value="${g.custom.even[1]}"></label>
      <label class="f">${t('Niskie (1–25)')} min<input type="number" id="cLo0" min="0" max="5" value="${g.custom.low[0]}"></label><label class="f">max<input type="number" id="cLo1" min="0" max="5" value="${g.custom.low[1]}"></label></div>
      <div class="row"><label class="f">${t('Suma')} min<input type="number" id="cS0" min="15" max="240" value="${g.custom.sum[0]}"></label><label class="f">max<input type="number" id="cS1" min="15" max="240" value="${g.custom.sum[1]}"></label></div>
      <label class="f"><input type="checkbox" id="cCons" ${g.custom.allowConsecutive ? 'checked' : ''}> ${t('Dozwolone liczby kolejne')}</label></details>` : ''}
    <details><summary>${t('Zablokuj / wyklucz liczby')}</summary><p class="small muted">${t('Dotknij raz: zablokuj, dwa razy: wyklucz, trzy razy: wyczyść.')}</p>
      <div class="numgrid" id="ngMain">${Array.from({ length: 50 }, (_, i) => `<button type="button" data-n="${i + 1}" class="${sel.main[i + 1] || ''}">${i + 1}</button>`).join('')}</div>
      <div class="numgrid euro" id="ngEuro" style="margin-top:8px">${Array.from({ length: CURRENT.euroMax }, (_, i) => `<button type="button" data-n="${i + 1}" class="${sel.euro[i + 1] || ''}">${i + 1}</button>`).join('')}</div>
      <button class="btn sm" id="clearSel" style="margin-top:8px">${t('Wyczyść')}</button></details>
    <div class="row" style="margin-top:12px"><button class="btn primary" id="genBtn">${t('Generuj')}</button><button class="btn" id="cmpBtn">${t('Porównaj modele')}</button></div></div>
    <div id="genOut"></div>`;
  root.querySelectorAll('#modes button').forEach((b) => b.onclick = () => { g.mode = b.dataset.m; refresh('generator'); });
  $('#cnt').oninput = (e) => { g.count = +e.target.value; $('#cntV').textContent = g.count; };
  const cycle = (kind) => (e) => {
    const b = e.target.closest('button'); if (!b) return;
    const n = +b.dataset.n, cur = sel[kind][n] || '';
    const next = cur === '' ? 'locked' : cur === 'locked' ? 'excl' : '';
    if (next) sel[kind][n] = next; else delete sel[kind][n];
    b.className = next;
  };
  $('#ngMain').onclick = cycle('main'); $('#ngEuro').onclick = cycle('euro');
  $('#clearSel').onclick = () => { S.genSel = { main: {}, euro: {} }; refresh('generator'); };
  const readCustom = () => {
    if (g.mode !== 'custom') return;
    g.custom = { base: DEFAULTS[$('#cBase').value], even: [+$('#cEv0').value, +$('#cEv1').value], low: [+$('#cLo0').value, +$('#cLo1').value], sum: [+$('#cS0').value, +$('#cS1').value], allowConsecutive: $('#cCons').checked };
  };
  const req = (mode) => ({ mode, count: g.count, custom: g.custom, lockedMain: chosen('main', 'locked'), excludedMain: chosen('main', 'excl'), lockedEuro: chosen('euro', 'locked'), excludedEuro: chosen('euro', 'excl'),
    statisticalModel: ch && ch.family !== 'uniform' ? ch.config : DEFAULTS.bayesian });
  const show = (results, title = '') => {
    S.genResults = results;
    $('#genOut').innerHTML = `${title ? `<h2>${esc(title)}</h2>` : ''}${results.map((r, i) => `<div class="card"><div class="row spread"><b>#${i + 1} · ${esc(r.modelName)}</b><span class="small muted">${t('Wynik modelu')}: ${nf(r.score, 3)}</span></div>${ticketHTML(r.ticket)}
      <details><summary class="small">${t('Uzasadnienie')}</summary><ul class="small">${r.rationale.map((x) => `<li>${esc(x)}</li>`).join('')}</ul></details>
      <div class="row spread small"><span class="muted">P(5+2) = 1 : ${combinations(CURRENT).toLocaleString('pl-PL')}</span><button class="btn sm" data-fav="${i}">${t('Zapisz do ulubionych')}</button></div></div>`).join('')}
      <p class="small muted">${t('Wynik modelu to średni iloraz prawdopodobieństwa liczb według modelu do wartości losowej. NIE jest to szansa wygranej.')}</p>${disclaimer()}`;
    $('#genOut').querySelectorAll('[data-fav]').forEach((b) => b.onclick = async () => { const r = S.genResults[+b.dataset.fav]; S.favorites.push({ id: crypto.randomUUID(), name: `${MODES[r.mode]} ${new Date().toLocaleDateString('pl-PL')}`, ticket: r.ticket, mode: r.mode, model: r.model, createdAt: new Date().toISOString() }); await save('favorites'); toast(t('Zapisano')); });
  };
  $('#genBtn').onclick = () => { try { readCustom(); show(generate(req(g.mode), S.draws)); } catch (e) { toast(e.message, 4000); } };
  $('#cmpBtn').onclick = () => {
    try {
      readCustom();
      const out = ['random', 'statistical', 'aiEnsemble', 'historicalFrequency'].map((m) => generate({ ...req(m), count: 1 }, S.draws)[0]);
      show(out, t('Porównaj modele'));
    } catch (e) { toast(e.message, 4000); }
  };
  if (S.genResults.length) show(S.genResults);
};

// ---- AI Learning Center ----
VIEWS.learning = (root) => {
  if (!S.learning) S.learning = newState();
  const s = S.learning, sum = learningSummary(s), ps = sum.prospective;
  const nextT = s.ledger.length ? s.ledger.at(-1).targetDay : null;
  const nextPreds = nextT ? s.ledger.filter((r) => r.targetDay === nextT) : [];
  const champSeries = (() => {
    const by = new Map(); s.skillHistory.forEach((p) => { if (!by.has(p.modelVersionId)) by.set(p.modelVersionId, []); by.get(p.modelVersionId).push(p.holdoutSkill * 100); });
    return [...by.entries()].filter(([, v]) => v.length > 1).slice(0, 5).map(([k, v]) => ({ name: k, values: v }));
  })();
  root.innerHTML = `
    ${s.origin === 'cloud' ? `<div class="verdict ok">${t('Uczenie w chmurze (GitHub Actions)')}: cykle uruchamiane automatycznie po każdym losowaniu; prognozy zapisywane przed losowaniem są publiczne w historii repozytorium.</div>` : ''}
    <div class="verdict ${sum.anyEdge ? 'warn' : ''}">${esc(sum.verdict || t('Żaden model nie wykazał przewagi nad losowym wyborem liczb. Domyślną metodą jest generator losowy.'))}</div>
    <div class="grid">
      <div class="tile"><div class="l">${t('Cykle uczenia')}</div><div class="v">${sum.cycles}</div></div>
      <div class="tile"><div class="l">${t('Ostatni trening')}</div><div class="v" style="font-size:15px">${dtFmt(sum.lastTraining)}</div></div>
      <div class="tile"><div class="l">${t('Wersje modeli')}</div><div class="v">${sum.versions}</div></div>
      <div class="tile"><div class="l">${t('Generacja mistrza')}</div><div class="v">${esc(sum.champion.id)}</div></div>
      <div class="tile"><div class="l">${t('Prognozy zapisane przed losowaniem')}</div><div class="v">${sum.predictions}</div></div>
      <div class="tile"><div class="l">${t('Ocenione prognozy')}</div><div class="v">${sum.evaluated}</div></div>
      <div class="tile"><div class="l">${t('Eksperymenty')}</div><div class="v">${sum.experiments}</div></div>
      <div class="tile"><div class="l">${t('Hipotezy potwierdzone')} / ${t('Hipotezy odrzucone')}</div><div class="v">${sum.confirmed} / ${sum.rejected}</div></div>
      <div class="tile"><div class="l">${t('Integralność łańcucha prognoz')}</div><div class="v" style="color:${sum.chainOk ? 'var(--ok)' : 'var(--bad)'}">${sum.chainOk ? t('nienaruszony') : t('NARUSZONY')}</div></div>
    </div>
    <div class="card" style="margin-top:12px"><div class="row"><button class="btn primary" id="deepBtn" ${S.draws.length < 50 ? 'disabled' : ''}>${t('Uruchom głęboką analizę')}</button><button class="btn" id="cycleBtn" ${S.draws.length < 50 ? 'disabled' : ''}>${t('Uruchom cykl uczenia')}</button><a class="btn" href="#/models">${t('Modele AI')}</a></div>
      <p class="small muted">${t('Głęboka analiza trwa kilka minut. Najlepiej uruchamiać ją przy ładowaniu telefonu.')}${s.origin === 'cloud' ? ' Ręczny cykl przełącza na stan lokalny (prognozy lokalne).' : ''}</p></div>
    <div id="lbusy"></div>
    <div class="card"><h2>${t('Najlepszy wynik poza zbiorem treningowym')}</h2>${sum.bestHoldout ? `<div class="kv"><div>${t('Model')}</div><div>${esc(sum.bestHoldout.name)}</div><div>${t('Brier skill')}</div><div>${pct(sum.bestHoldout.brierSkill, 4)}</div><div>${t('p Holma')}</div><div>${pfmt(sum.bestHoldout.holmP)}</div><div>${t('Średnia trafień')}</div><div>${nf(sum.bestHoldout.meanMainHits, 3)} (losowo 0,500)</div></div>` : `<p class="muted">${t('Brak danych')}</p>`}
      ${champSeries.length ? `<h3>${t('Skuteczność w czasie')} (Brier skill %, zbiór testowy)</h3>${lines(champSeries, { ref: 0 })}` : ''}</div>
    <div class="card"><h2>${t('Prognozy prospektywne')}</h2><div class="scroll"><table><tr><th>${t('Model')}</th><th>${t('losowań')}</th><th>${t('Średnia trafień')}</th><th>${t('Brier skill')}</th><th>p</th></tr>
      ${Object.values(ps).map((p) => `<tr><td>${esc(p.modelVersionId)}</td><td>${p.evaluatedDraws}</td><td>${nf(p.meanMainHits, 3)}</td><td>${pct(p.brierSkill, 3)}</td><td>${pfmt(p.p)}</td></tr>`).join('') || `<tr><td colspan="5" class="muted">${t('Brak danych')}</td></tr>`}</table></div>
      <p class="small muted">Promocja challengera wymaga ≥ 20 prospektywnych losowań i p Holma &lt; 0,05. Mistrz gorszy od losowego jest automatycznie wycofywany (rollback).</p></div>
    <div class="card"><h2>${t('Prognozy na najbliższe losowanie')} ${nextT ? '· ' + dateFmt(nextT) : ''}</h2>${nextPreds.slice(0, 12).map((r) => `<div style="margin:6px 0"><div class="small muted">${esc(r.modelVersionId)} · ${dtFmt(r.createdAt)} · #${r.sequence} · ${r.hash.slice(0, 12)}…</div>${ticketHTML(r.tickets[0], null, true)}</div>`).join('') || `<p class="muted">${t('Brak danych')}</p>`}</div>
    <div class="card"><h2>${t('Rejestr eksperymentów')}</h2><div class="scroll"><table><tr><th>Hipoteza</th><th>n</th><th>p</th><th>q</th><th>${t('Status')}</th></tr>${s.experiments.slice(-25).reverse().map((e) => `<tr><td>${esc(e.title)}</td><td>${e.drawCount}</td><td>${pfmt(e.p)}</td><td>${pfmt(e.q)}</td><td>${{ confirmed: 'potwierdzona', rejected: 'odrzucona', inconclusive: 'niepotwierdzona' }[e.status]}</td></tr>`).join('')}</table></div></div>
    <div class="card"><h2>${t('Dziennik decyzji')}</h2><ul class="list log">${s.log.slice(-80).reverse().map((l) => `<li class="k-${l.kind}"><span class="muted">${dtFmt(l.date)}</span> ${esc(l.message)}</li>`).join('') || `<li class="muted">${t('Brak danych')}</li>`}</ul></div>`;
  const run = async (deep) => {
    if (S.busy) return toast(t('Trwa uczenie…'));
    S.busy = 'learning';
    $('#lbusy').innerHTML = busyUI(t('Trwa uczenie…'));
    const prog = bindBusy();
    try {
      const base = { ...S.learning }; delete base.origin;
      S.learning = await runTask('learning', { state: base, draws: S.draws, deep, trigger: deep ? 'głęboka analiza (ręcznie)' : 'ręcznie' }, prog);
      await save('learning');
    } catch (e) { toast(e.message, 4000); } finally { S.busy = null; }
    refresh('learning');
  };
  $('#deepBtn').onclick = () => run(true);
  $('#cycleBtn').onclick = () => run(false);
};

// ---- Modele AI ----
VIEWS.models = (root) => {
  if (!S.learning) S.learning = newState();
  const s = S.learning, ps = prospectiveStats(s.evaluations), bt = s.lastBacktest;
  const fams = Object.keys(FAMILIES);
  root.innerHTML = fams.map((f) => {
    const vs = s.versions.filter((v) => v.family === f).sort((a, b) => b.version - a.version);
    const cur = vs.find((v) => v.status !== 'retired') || vs[0];
    if (!cur) return '';
    const res = bt?.results.find((r) => r.versionId === cur.id || r.fingerprint === cur.fingerprint);
    return `<div class="card"><div class="row spread"><h2>${esc(FAMILIES[f].name)}</h2><span class="pill ${cur.status}">${statusLabel(cur.status)}</span></div>
      <p class="small muted">${t('Ograniczenia')}: ${esc(FAMILIES[f].limits)}</p>
      <div class="kv"><div>${t('Wersja')}</div><div>${esc(cur.id)}</div><div>${t('Konfiguracja')}</div><div class="small">${esc(cur.fingerprint)}</div>
      <div>${t('Jakość (zbiór testowy)')}</div><div>${res ? `${pct(res.brierSkill, 3)}${f === 'uniform' ? ' (odniesienie)' : ` · p Holma ${pfmt(res.holmP)}`}` : '–'}</div>
      <div>${t('Jakość prospektywna')}</div><div>${ps[cur.id] ? `${pct(ps[cur.id].brierSkill, 3)} · n=${ps[cur.id].evaluatedDraws}` : '–'}</div></div>
      <label class="f"><input type="checkbox" data-en="${cur.id}" ${cur.enabled ? 'checked' : ''} ${f === 'uniform' ? 'disabled' : ''}> ${t('Włączony')}${f === 'uniform' ? ' (model referencyjny – zawsze aktywny)' : ''}</label>
      ${vs.length > 1 ? `<details><summary class="small">${t('Historia wersji')} (${vs.length})</summary><ul class="small">${vs.map((v) => `<li>${esc(v.id)} – ${statusLabel(v.status)} – ${esc(v.origin)} – ${dtFmt(v.createdAt)}${v.validation ? ` – test ${pct(v.validation.holdoutSkill, 3)}` : ''}</li>`).join('')}</ul></details>` : ''}</div>`;
  }).join('') + `<p class="small muted">XGBoost/LSTM: ocenione w module Python (analytics/scripts/run_experiments.py) – bez przewagi mniejszych modeli tej klasy i przy ~1000 losowaniach nie są uzasadnione, więc nie są wdrożone.</p>`;
  root.querySelectorAll('[data-en]').forEach((c) => c.onchange = async () => { setEnabled(S.learning, c.dataset.en, c.checked); await save('learning'); });
};

// ---- Historia ----
VIEWS.history = (root) => {
  const q = S.histQ || '', lim = S.histLim || 60;
  const list = [...S.draws].reverse().filter((d) => !q || d.date.includes(q) || dateFmt(d.date).includes(q) || d.main.includes(+q) || d.euro.includes(+q));
  const miss = missingDraws(S.draws);
  root.innerHTML = `<div class="card"><div class="row"><button class="btn primary" id="syncBtn">${t('Aktualizuj wyniki')}</button><button class="btn" id="impBtn">${t('Importuj CSV/JSON')}</button><button class="btn" id="csvBtn">${t('Eksportuj CSV')}</button><button class="btn" id="jsonBtn">${t('Eksportuj JSON')}</button><button class="btn" id="addBtn">${t('Dodaj losowanie ręcznie')}</button></div>
      <p class="small muted">${S.serverMeta ? `Dane z repozytorium: ${S.serverMeta.count} losowań, aktualizacja ${dtFmt(S.serverMeta.updatedAt)} (${esc(S.serverMeta.source || '')}).` : ''}</p></div>
    <div class="card"><h2>${t('Braki w danych')}</h2><p class="small">${miss.length ? miss.slice(0, 30).map(dateFmt).join(', ') + (miss.length > 30 ? ` … (+${miss.length - 30})` : '') : t('Brak luk w harmonogramie.')}</p>
      ${S.conflicts?.length ? `<h3>${t('Konflikty')}</h3><ul class="small">${S.conflicts.map((c) => `<li>${dateFmt(c.existing.date)}: ${c.existing.main.join(',')}+${c.existing.euro.join(',')} vs ${c.incoming.main.join(',')}+${c.incoming.euro.join(',')} (${esc(c.incoming.source)})</li>`).join('')}</ul>` : ''}</div>
    <div class="card"><input id="q" placeholder="${t('Szukaj (data lub liczba)')}" value="${esc(q)}"><div class="scroll"><table><tr><th>${t('Data')}</th><th>${t('Nr')}</th><th>${t('Liczby')}</th><th>${t('Okres zasad')}</th></tr>
      ${list.slice(0, lim).map((d) => `<tr><td>${dateFmt(d.date)}</td><td>${d.number ?? ''}</td><td>${ticketHTML(d, null, true)}</td><td class="small muted">${d.ruleSetId}</td></tr>`).join('')}</table></div>
      ${list.length > lim ? `<button class="btn" id="moreBtn" style="margin-top:8px">${t('Pokaż więcej')} (${list.length - lim})</button>` : ''}</div>`;
  $('#q').onchange = (e) => { S.histQ = e.target.value.trim(); S.histLim = 60; refresh('history'); };
  $('#moreBtn')?.addEventListener('click', () => { S.histLim = lim + 200; refresh('history'); });
  $('#syncBtn').onclick = async () => { await sync(true); refresh('history'); };
  $('#impBtn').onclick = () => importFile().then(() => refresh('history'));
  $('#csvBtn').onclick = () => download('eurojackpot.csv', toCSV(S.draws), 'text/csv');
  $('#jsonBtn').onclick = () => download('eurojackpot.json', toJSON(S.draws), 'application/json');
  $('#addBtn').onclick = () => {
    const d = $('#dialog');
    $('#dialogBody').innerHTML = `<h2>${t('Dodaj losowanie ręcznie')}</h2><label class="f">${t('Data')}<input type="date" id="dD" required></label>
      <label class="f">${t('Liczby główne')} (5, przecinki)<input id="dM" inputmode="numeric" placeholder="1,4,17,24,47"></label><label class="f">${t('Liczby dodatkowe')} (2)<input id="dE" inputmode="numeric" placeholder="7,8"></label>
      <label class="f">${t('Nr')}<input id="dN" inputmode="numeric"></label><p id="dErr" class="small" style="color:var(--bad)"></p>
      <div class="row" style="justify-content:flex-end"><button class="btn" value="cancel">${t('Anuluj')}</button><button class="btn primary" id="dOk" value="ok">${t('Zapisz')}</button></div>`;
    $('#dOk').onclick = async (ev) => {
      ev.preventDefault();
      const nums = (s) => s.split(/[,;\s]+/).filter(Boolean).map(Number);
      const dr = makeDraw({ date: $('#dD').value, main: nums($('#dM').value), euro: nums($('#dE').value), number: $('#dN').value || null, source: 'ręcznie' });
      const errs = validateDraw(dr);
      if (errs.length) { $('#dErr').textContent = errs.join('; '); return; }
      await applyIncoming([dr], true); d.close(); refresh('history');
    };
    d.showModal();
  };
};

// ---- Moje zestawy ----
VIEWS.sets = (root) => {
  const last = S.draws.at(-1);
  root.innerHTML = `<div class="card"><h2>${t('Ulubione zestawy')}</h2>${S.favorites.length ? '' : `<p class="muted">${t('Brak zapisanych zestawów.')}</p>`}
    ${S.favorites.map((f, i) => {
      const hit = last ? { main: f.ticket.main.filter((x) => last.main.includes(x)), euro: f.ticket.euro.filter((x) => last.euro.includes(x)) } : null;
      const tier = hit ? tierOf(hit.main.length, hit.euro.length) : 0;
      return `<div style="margin:10px 0;padding-bottom:10px;border-bottom:1px solid var(--line)"><div class="row spread"><input value="${esc(f.name)}" data-name="${i}" style="max-width:60%"><button class="btn sm danger" data-del="${i}">${t('Usuń')}</button></div>
        <div style="margin-top:6px">${ticketHTML(f.ticket, hit)}</div><div class="small muted">${last ? `${t('Sprawdź z ostatnim losowaniem')} (${dateFmt(last.date)}): ${hit.main.length}+${hit.euro.length}${tier ? ` → klasa ${tier}` : ''}` : ''} · ${esc(MODES[f.mode] || '')}</div></div>`;
    }).join('')}
    <button class="btn" id="addFav">${t('Dodaj')}</button></div>`;
  root.querySelectorAll('[data-del]').forEach((b) => b.onclick = async () => { S.favorites.splice(+b.dataset.del, 1); await save('favorites'); refresh('sets'); });
  root.querySelectorAll('[data-name]').forEach((inp) => inp.onchange = async () => { S.favorites[+inp.dataset.name].name = inp.value; await save('favorites'); });
  $('#addFav').onclick = () => {
    const d = $('#dialog');
    $('#dialogBody').innerHTML = `<h2>${t('Dodaj')}</h2><label class="f">${t('Nazwa')}<input id="fN" value="Mój zestaw"></label><label class="f">${t('Liczby główne')} (5)<input id="fM" inputmode="numeric"></label><label class="f">${t('Liczby dodatkowe')} (2, 1–${CURRENT.euroMax})<input id="fE" inputmode="numeric"></label><p id="fErr" class="small" style="color:var(--bad)"></p>
      <div class="row" style="justify-content:flex-end"><button class="btn" value="cancel">${t('Anuluj')}</button><button class="btn primary" id="fOk">${t('Zapisz')}</button></div>`;
    $('#fOk').onclick = async (ev) => {
      ev.preventDefault();
      const nums = (s) => s.split(/[,;\s]+/).filter(Boolean).map(Number).sort((a, b) => a - b);
      const m = nums($('#fM').value), e = nums($('#fE').value);
      const ok = m.length === 5 && new Set(m).size === 5 && m.every((x) => x >= 1 && x <= 50) && e.length === 2 && new Set(e).size === 2 && e.every((x) => x >= 1 && x <= CURRENT.euroMax);
      if (!ok) { $('#fErr').textContent = 'Nieprawidłowe liczby'; return; }
      S.favorites.push({ id: crypto.randomUUID(), name: $('#fN').value, ticket: { main: m, euro: e }, mode: 'manual', createdAt: new Date().toISOString() });
      await save('favorites'); d.close(); refresh('sets');
    };
    d.showModal();
  };
};

// ---- Backtesting ----
VIEWS.backtest = (root) => {
  const c = S.btCfg || (S.btCfg = { testDraws: 200, ticketsPerDraw: 10, randomRepetitions: 200, families: ['uniform', 'frequency', 'wma', 'ewma', 'bayesian', 'cooccurrence', 'ensemble'] });
  root.innerHTML = `<div class="card"><p class="small muted">Walk-forward: przed każdym losowaniem model widzi wyłącznie wcześniejsze wyniki. Ta sama liczba zestawów dla każdego modelu, rozkład referencyjny z powtórzonego generatora losowego, Brier score, przedziały ufności i korekta Holma.</p>
    <label class="f">${t('Losowań testowych')}<input type="number" id="bT" min="20" max="1000" value="${c.testDraws}"></label>
    <label class="f">${t('Zestawów na losowanie')}<input type="number" id="bK" min="1" max="50" value="${c.ticketsPerDraw}"></label>
    <label class="f">${t('Powtórzeń generatora losowego')}<input type="number" id="bR" min="20" max="2000" value="${c.randomRepetitions}"></label>
    <div class="row">${Object.keys(FAMILIES).map((f) => `<label class="small"><input type="checkbox" data-f="${f}" ${c.families.includes(f) ? 'checked' : ''} ${f === 'uniform' ? 'disabled' : ''}> ${FAMILIES[f].name}</label>`).join('')}</div>
    <div class="row" style="margin-top:10px"><button class="btn primary" id="btBtn" ${S.draws.length < 130 ? 'disabled' : ''}>${t('Uruchom backtest')}</button><a class="btn" href="#/montecarlo">${t('Monte Carlo')}</a></div>
    ${S.draws.length < 130 ? '<p class="small muted">Wymaga co najmniej 130 losowań.</p>' : ''}</div><div id="btBusy"></div><div id="btOut"></div>`;
  const show = (rep) => {
    $('#btOut').innerHTML = `<div class="verdict ${rep.anyBeatsRandom ? 'warn' : 'ok'}">${esc(rep.verdict)}</div>
      <div class="card"><h2>${t('Ranking')}</h2><div class="scroll"><table><tr><th>${t('Model')}</th><th>${t('Średnia trafień')} (95% CI)</th><th>Brier</th><th>${t('Brier skill')}</th><th>p</th><th>${t('p Holma')}</th><th>${t('Istotny')}</th></tr>
      ${rep.ranking.map((r) => `<tr><td>${esc(r.name)}</td><td>${nf(r.meanMainHits, 3)} (${nf(r.meanMainHitsCI.lower, 3)}–${nf(r.meanMainHitsCI.upper, 3)})</td><td>${nf(r.brier, 5)}</td><td>${pct(r.brierSkill, 3)}</td><td>${pfmt(r.brierP)}</td><td>${r.family === 'uniform' ? '–' : pfmt(r.holmP)}</td><td>${r.significant ? t('tak') : t('nie')}</td></tr>`).join('')}</table></div>
      <p class="small muted">Oczekiwana liczba trafień liczb głównych na zestaw: 0,500. 95% zakres generatora losowego: ${nf(rep.results[0].null95.lower, 3)}–${nf(rep.results[0].null95.upper, 3)}.</p>
      <h3>Skumulowana średnia trafień</h3>${lines(rep.results.map((r) => ({ name: r.name, values: r.cumulative })), { ref: 0.5 })}</div>${disclaimer()}`;
  };
  if (S.lastBacktest) show(S.lastBacktest);
  $('#btBtn').onclick = async () => {
    c.testDraws = +$('#bT').value; c.ticketsPerDraw = +$('#bK').value; c.randomRepetitions = +$('#bR').value;
    c.families = ['uniform', ...[...root.querySelectorAll('[data-f]')].filter((x) => x.checked && x.dataset.f !== 'uniform').map((x) => x.dataset.f)];
    $('#btBusy').innerHTML = busyUI(t('Obliczanie…'));
    const prog = bindBusy();
    try {
      S.lastBacktest = await runTask('backtest', { configs: c.families.map((f) => DEFAULTS[f]), draws: S.draws, config: { testDraws: c.testDraws, ticketsPerDraw: c.ticketsPerDraw, randomRepetitions: c.randomRepetitions, refitEvery: c.families.some((f) => ['randomForest', 'neuralNet', 'onlineLogistic'].includes(f)) ? 10 : 1 } }, prog);
      show(S.lastBacktest);
    } catch (e) { toast(e.message, 4000); }
    $('#btBusy').innerHTML = '';
  };
};

// ---- Monte Carlo ----
VIEWS.montecarlo = (root) => {
  const m = S.mcCfg || (S.mcCfg = { sims: 100000, tickets: 1 });
  root.innerHTML = `<div class="card"><label class="f">${t('Symulacje')}</label><div class="seg" id="mcN">${[10000, 100000, 1000000].map((n) => `<button data-n="${n}" class="${m.sims === n ? 'on' : ''}">${n.toLocaleString('pl-PL')}</button>`).join('')}</div>
    <p class="small muted">Strategie: Random, Historical Frequency, Bayesian, Ensemble – wobec losowań z uczciwego generatora.</p><button class="btn primary" id="mcBtn">${t('Uruchom symulację')}</button></div><div id="mcBusy"></div><div id="mcOut"></div>`;
  root.querySelectorAll('#mcN button').forEach((b) => b.onclick = () => { m.sims = +b.dataset.n; refresh('montecarlo'); });
  const show = (r) => {
    $('#mcOut').innerHTML = `<div class="verdict ok">${esc(r.note)}</div>` + r.results.map((x) => `<div class="card"><h2>${esc(x.name)}</h2>
      <div class="kv"><div>${t('Średnia trafień')}</div><div>${nf(x.meanMainHits, 4)} (${nf(x.meanMainHitsCI.lower, 4)}–${nf(x.meanMainHitsCI.upper, 4)})</div><div>P(dowolna wygrana)</div><div>${pct(x.anyPrizeRate, 3)} (teoria ${pct(anyPrizeProbability(), 3)})</div><div>χ² vs teoria</div><div>${nf(x.chiSquare, 2)}, p = ${pfmt(x.pValue)}</div></div>
      <h3>${t('Rozkład trafień vs teoria')}</h3>${bars(x.mainHits.map((v) => v / x.tickets), { labels: ['0', '1', '2', '3', '4', '5'] })}
      <details><summary class="small">${t('Klasa')}</summary><div class="scroll"><table><tr><th>${t('Klasa')}</th><th>n</th><th>${t('Szacunek')}</th><th>${t('Teoria')}</th></tr>${x.tiers.map((tt) => `<tr><td>${tt.label}</td><td>${tt.count}</td><td>${tt.estimate.toExponential(2)}</td><td>${tt.probability.toExponential(2)}</td></tr>`).join('')}</table></div></details></div>`).join('') + `<p class="small muted">Czas: ${nf(r.seconds, 1)} s</p>`;
  };
  if (S.lastMC) show(S.lastMC);
  $('#mcBtn').onclick = async () => {
    $('#mcBusy').innerHTML = busyUI(t('Obliczanie…'));
    const prog = bindBusy();
    try {
      S.lastMC = await runTask('montecarlo', { strategies: [['Random', 'uniform'], ['Historical Frequency', 'frequency'], ['Bayesian', 'bayesian'], ['Ensemble', 'ensemble']].map(([name, f]) => ({ name, config: DEFAULTS[f] })), draws: S.draws, simulations: m.sims, tickets: m.tickets, seed: 7 }, prog);
      show(S.lastMC);
    } catch (e) { toast(e.message, 4000); }
    $('#mcBusy').innerHTML = '';
  };
};

// ---- Budżet ----
VIEWS.budget = (root) => {
  const b = summarizeBudget(S.bets, S.wins, S.settings.monthlyLimit);
  root.innerHTML = `<div class="verdict ${b.exceeded ? 'warn' : ''}">${esc(b.message)}</div>
    <div class="grid"><div class="tile"><div class="l">${t('Wydatki')}</div><div class="v">${money(b.spent)}</div></div><div class="tile"><div class="l">${t('Wygrane')}</div><div class="v">${money(b.won)}</div></div>
    <div class="tile"><div class="l">${t('Bilans')}</div><div class="v" style="color:${b.balance < 0 ? 'var(--bad)' : 'var(--ok)'}">${money(b.balance)}</div></div><div class="tile"><div class="l">ROI</div><div class="v">${b.roi === null ? '–' : pct(b.roi, 1)}</div></div>
    <div class="tile"><div class="l">${t('Ten tydzień')}</div><div class="v">${money(b.week)}</div></div><div class="tile"><div class="l">${t('Ten miesiąc')}</div><div class="v">${money(b.month)}</div>${b.used !== null ? `<div class="progress"><div style="width:${Math.min(100, b.used * 100)}%;background:${b.exceeded ? 'var(--bad)' : 'var(--gold)'}"></div></div>` : ''}</div>
    <div class="tile"><div class="l">${t('Ten rok')}</div><div class="v">${money(b.year)}</div></div></div>
    <div class="card" style="margin-top:12px"><label class="f">${t('Limit miesięczny (PLN)')}<input type="number" id="lim" min="0" step="10" value="${S.settings.monthlyLimit ?? ''}"></label>
      <div class="row"><button class="btn" id="addBet">${t('Dodaj zakład')}</button><button class="btn" id="addWin">${t('Dodaj wygraną')}</button></div></div>
    ${b.monthly.length ? `<div class="card"><h2>${t('Historia miesięczna')}</h2>${bars(b.monthly.map((m) => m.spent), { labels: b.monthly.map((m) => m.label.slice(2)), color: 'var(--muted)' })}
      <div class="scroll"><table><tr><th>Miesiąc</th><th>${t('Wydatki')}</th><th>${t('Wygrane')}</th><th>${t('Bilans')}</th></tr>${b.monthly.slice().reverse().map((m) => `<tr><td>${m.label}</td><td>${money(m.spent)}</td><td>${money(m.won)}</td><td>${money(m.won - m.spent)}</td></tr>`).join('')}</table></div></div>` : ''}
    <div class="card"><ul class="list small">${[...S.bets.map((x, i) => ({ ...x, k: 'bet', i })), ...S.wins.map((x, i) => ({ ...x, k: 'win', i }))].sort((a, c) => (a.date < c.date ? 1 : -1)).slice(0, 50)
      .map((x) => `<li class="row spread"><span>${dateFmt(x.date)} · ${x.k === 'bet' ? `${x.lines} × ${money(x.costPerLine)}` : `+${money(x.amount)}`} ${esc(x.note || '')}</span><button class="btn sm danger" data-k="${x.k}" data-i="${x.i}">${t('Usuń')}</button></li>`).join('')}</ul></div>
    <p class="small muted">${t('Aplikacja nie kupuje zakładów i nie zachęca do gry. Jeśli gra przestaje być rozrywką, skorzystaj z pomocy: Telefon zaufania dla osób uzależnionych behawioralnie 801 889 880.')}</p>`;
  $('#lim').onchange = async (e) => { S.settings.monthlyLimit = e.target.value === '' ? null : +e.target.value; await saveSettings(); refresh('budget'); };
  root.querySelectorAll('[data-k]').forEach((btn) => btn.onclick = async () => { const k = btn.dataset.k === 'bet' ? 'bets' : 'wins'; S[k].splice(+btn.dataset.i, 1); await save(k); refresh('budget'); });
  const form = (kind) => {
    const d = $('#dialog'), today = new Date().toISOString().slice(0, 10);
    $('#dialogBody').innerHTML = `<h2>${kind === 'bet' ? t('Dodaj zakład') : t('Dodaj wygraną')}</h2><label class="f">${t('Data')}<input type="date" id="bD" value="${today}"></label>
      ${kind === 'bet' ? `<label class="f">${t('Liczba zakładów')}<input type="number" id="bL" min="1" value="1"></label><label class="f">${t('Koszt zakładu (PLN)')}<input type="number" id="bC" step="0.5" value="${S.settings.costPerLine}"></label>` : `<label class="f">${t('Kwota (PLN)')}<input type="number" id="bA" step="0.01" min="0"></label>`}
      <label class="f">${t('Notatka')}<input id="bNote"></label><div class="row" style="justify-content:flex-end"><button class="btn" value="cancel">${t('Anuluj')}</button><button class="btn primary" id="bOk">${t('Zapisz')}</button></div>`;
    $('#bOk').onclick = async (ev) => {
      ev.preventDefault();
      const date = new Date($('#bD').value + 'T12:00:00').toISOString();
      if (kind === 'bet') { const lines = +$('#bL').value, cost = +$('#bC').value; if (!(lines > 0 && cost >= 0)) return; S.bets.push({ date, lines, costPerLine: cost, note: $('#bNote').value }); await save('bets'); }
      else { const amount = +$('#bA').value; if (!(amount >= 0)) return; S.wins.push({ date, amount, note: $('#bNote').value }); await save('wins'); }
      d.close(); refresh('budget');
    };
    d.showModal();
  };
  $('#addBet').onclick = () => form('bet');
  $('#addWin').onclick = () => form('win');
};

// ---- Więcej ----
VIEWS.more = (root) => {
  root.innerHTML = `<div class="card menu">${[['models', 'Modele AI'], ['history', 'Historia losowań'], ['sets', 'Moje zestawy'], ['backtest', 'Backtesting'], ['montecarlo', 'Monte Carlo'], ['budget', 'Budżet'], ['settings', 'Ustawienia']]
    .map(([k, l]) => `<a href="#/${k}">${t(l)}<span class="muted">›</span></a>`).join('')}</div>
    <div class="card"><h2>${t('Instalacja na iPhonie')}</h2><p class="small">${t('W Safari: Udostępnij → Do ekranu początkowego.')}</p></div>`;
};

// ---- Ustawienia ----
VIEWS.settings = (root) => {
  const st = S.settings;
  root.innerHTML = `<div class="card"><label class="f">${t('Język')}<select id="sLang"><option value="pl" ${st.lang === 'pl' ? 'selected' : ''}>Polski</option><option value="en" ${st.lang === 'en' ? 'selected' : ''}>English</option></select></label>
    <label class="f">${t('Motyw')}<select id="sTheme">${['system', 'light', 'dark'].map((v) => `<option value="${v}" ${st.theme === v ? 'selected' : ''}>${t({ system: 'systemowy', light: 'jasny', dark: 'ciemny' }[v])}</option>`).join('')}</select></label>
    ${S.auth ? '' : `<label class="f"><input type="checkbox" id="sFace" ${st.faceId ? 'checked' : ''}> ${t('Blokada Face ID / Touch ID')}</label>
    <p class="small muted">Lokalna blokada przez WebAuthn (biometria urządzenia). Chroni przed przypadkowym podglądem – dane i tak nie opuszczają telefonu.</p>`}
    <label class="f"><input type="checkbox" id="sAuto" ${st.autoLearn ? 'checked' : ''}> ${t('Automatyczne uczenie lokalne po nowych losowaniach')}</label></div>
    <div class="card" id="authCard"><h2>${t('Logowanie')}</h2>${S.auth
      ? `<p class="small">${t('Zalogowano jako')} <b>${esc(S.auth.login)}</b>. ${t('Dane na tym urządzeniu są zaszyfrowane (AES-256) kluczem z Twojego hasła.')}</p>
        <div class="row"><button class="btn" id="aLogout">${t('Wyloguj')}</button><button class="btn" id="aChange">${t('Zmień hasło')}</button><button class="btn danger" id="aOff">${t('Wyłącz logowanie')}</button></div>`
      : `<p class="small">${t('Ustaw login i hasło – aplikacja będzie o nie pytać przy każdym uruchomieniu, a Twoje dane (zestawy, budżet, ustawienia) zostaną zaszyfrowane na tym urządzeniu.')}</p>
        <button class="btn primary" id="aOn">${t('Włącz logowanie')}</button>`}
      <p class="small muted">${t('Hasło nie jest nigdzie wysyłane ani zapisywane. Jeśli je zapomnisz, dane z tego urządzenia trzeba będzie usunąć (wyniki losowań pobiorą się ponownie). Sama strona i wyniki losowań pozostają publiczne.')}</p></div>
    <div class="card"><h2>${t('Źródło danych')}</h2><p class="small">1. ${t('Wyniki z repozytorium (aktualizowane automatycznie po losowaniach)')}<br>2. ${t('Bezpośrednio z API LOTTO (wymaga klucza; może być blokowane przez CORS)')}</p>
      <label class="f">${t('Klucz API LOTTO (opcjonalnie)')}<input id="sKey" type="password" autocomplete="off" value="${esc(st.apiKey)}"></label><p class="small muted">${t('Klucz zostaje tylko na tym urządzeniu.')}</p>
      <details><summary class="small">Zaawansowane: punkt końcowy API</summary><label class="f">Base URL<input id="sBase" value="${esc(st.apiBase)}"></label><label class="f">Szablon ścieżki<textarea id="sTpl" rows="3">${esc(st.apiTemplate)}</textarea></label></details></div>
    <div class="card"><h2>${t('Kopia zapasowa')}</h2><div class="row"><button class="btn" id="bkExp">${t('Eksportuj kopię')}</button><button class="btn" id="bkImp">${t('Przywróć kopię')}</button><button class="btn danger" id="wipe">${t('Usuń wszystkie dane')}</button></div></div>
    <div class="card"><h2>${t('O aplikacji')}</h2><p class="small">${t('Wersja aplikacji')}: ${APP_VERSION}. Kod: <a href="https://github.com/askalecki-commits/Eurojackpot-intelligence" rel="noopener">GitHub</a>. Dane lokalne (IndexedDB), brak konta, brak analityki i reklam. Wyniki losowań: oficjalne archiwum LOTTO Bayern (pobierane automatycznie przez GitHub Actions; bez klucza) oraz opcjonalnie developers.lotto.pl (oficjalne API LOTTO, wymaga klucza).</p>${disclaimer()}</div>`;
  $('#sLang').onchange = async (e) => { st.lang = e.target.value; await saveSettings(); applySettings(); route(); };
  $('#sTheme').onchange = async (e) => { st.theme = e.target.value; await saveSettings(); applySettings(); };
  $('#sAuto').onchange = async (e) => { st.autoLearn = e.target.checked; await saveSettings(); };
  $('#sKey').onchange = async (e) => { st.apiKey = e.target.value.trim(); await saveSettings(); toast(t('Zapisano')); };
  $('#sBase').onchange = async (e) => { if (!/^https:\/\//.test(e.target.value)) return toast('Wymagany adres https://'); st.apiBase = e.target.value.trim(); await saveSettings(); };
  $('#sTpl').onchange = async (e) => { st.apiTemplate = e.target.value.trim(); await saveSettings(); };
  $('#aOn')?.addEventListener('click', async () => { if (await authScreen('setup', { cancellable: true })) { toast(t('Logowanie włączone')); route(); } });
  $('#aLogout')?.addEventListener('click', () => auth.logout());
  $('#aChange')?.addEventListener('click', async () => { if (await authScreen('change', { cancellable: true })) toast(t('Hasło zmienione')); });
  $('#aOff')?.addEventListener('click', async () => {
    if (!(await confirmDialog(t('Wyłączyć logowanie? Dane zostaną odszyfrowane na tym urządzeniu.')))) return;
    await auth.disable(); S.auth = null; localStorage.setItem(SKIP_KEY, '1'); toast(t('Logowanie wyłączone')); route();
  });
  $('#sFace') && ($('#sFace').onchange = async (e) => {
    if (e.target.checked) {
      try { st.credId = await registerBiometric(); st.faceId = true; toast(t('Zapisano')); } catch (err) { e.target.checked = false; toast('Biometria niedostępna: ' + err.message, 4000); }
    } else { st.faceId = false; st.credId = null; }
    await saveSettings();
  });
  $('#bkExp').onclick = async () => download(`eji-backup-${new Date().toISOString().slice(0, 10)}.json`, JSON.stringify({ format: 'eurojackpot-intelligence/backup', version: 1, createdAt: new Date().toISOString(), data: await store.exportAll() }), 'application/json');
  $('#bkImp').onclick = async () => {
    const f = await pickFile('.json,application/json'); if (!f) return;
    try { const obj = JSON.parse(await f.text()); if (obj.format !== 'eurojackpot-intelligence/backup') throw new Error('nieznany format'); await store.importAll(obj.data); await load(); toast(t('Zapisano')); route(); } catch (err) { toast('Błąd: ' + err.message, 4000); }
  };
  $('#wipe').onclick = async () => { if (await confirmDialog(t('Czy na pewno usunąć wszystkie dane z tego urządzenia?'))) { await store.clearAll(); store.setKey(null); S.auth = null; await load(); toast(t('Usunięto')); route(); } };
};

// ---------- biometria (WebAuthn, weryfikacja lokalna) ----------
const b64 = (buf) => btoa(String.fromCharCode(...new Uint8Array(buf)));
const unb64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
async function registerBiometric() {
  if (!window.PublicKeyCredential) throw new Error('brak WebAuthn');
  const cred = await navigator.credentials.create({ publicKey: {
    challenge: crypto.getRandomValues(new Uint8Array(32)), rp: { name: 'EuroJackpot Intelligence' },
    user: { id: crypto.getRandomValues(new Uint8Array(16)), name: 'eji-local', displayName: 'EuroJackpot Intelligence' },
    pubKeyCredParams: [{ type: 'public-key', alg: -7 }, { type: 'public-key', alg: -257 }],
    authenticatorSelection: { authenticatorAttachment: 'platform', userVerification: 'required', residentKey: 'discouraged' }, timeout: 60000 } });
  return b64(cred.rawId);
}
async function unlockBiometric() {
  await navigator.credentials.get({ publicKey: { challenge: crypto.getRandomValues(new Uint8Array(32)), allowCredentials: [{ type: 'public-key', id: unb64(S.settings.credId) }], userVerification: 'required', timeout: 60000 } });
}
async function lockGate() {
  if (!S.settings.faceId || !S.settings.credId) return;
  const lock = $('#lock'); lock.hidden = false;
  await new Promise((resolve) => {
    $('#unlockBtn').onclick = async () => { try { await unlockBiometric(); lock.hidden = true; resolve(); } catch (e) { $('#lockMsg').textContent = e.message; } };
  });
}

// ---------- logowanie (lokalne konto, szyfrowanie danych) ----------
const SKIP_KEY = 'eji-auth-skip';
/** Ekran logowania. mode: login | setup | change. Zwraca true po sukcesie, false po rezygnacji. */
function authScreen(mode, { cancellable = false } = {}) {
  const box = $('#auth'), form = $('#authForm'), msg = $('#authMsg');
  const L = $('#authLogin'), P = $('#authPass'), P2 = $('#authPass2');
  const titles = { login: t('Logowanie'), setup: t('Utwórz konto'), change: t('Zmień hasło') };
  $('#authTitle').textContent = titles[mode];
  $('#authInfo').textContent = mode === 'setup' ? t('Login i hasło zabezpieczą aplikację na tym telefonie. Dane zostaną zaszyfrowane.')
    : mode === 'change' ? t('Podaj obecne hasło, a potem nowe (dwa razy).') : '';
  $('#authPass2Row').hidden = mode === 'login';
  P.autocomplete = mode === 'setup' ? 'new-password' : 'current-password';
  P.placeholder = mode === 'change' ? t('obecne hasło') : '';
  P2.placeholder = mode === 'change' ? t('nowe hasło') : '';
  $('#authSubmit').textContent = mode === 'login' ? t('Zaloguj') : mode === 'setup' ? t('Utwórz konto') : t('Zmień hasło');
  $('#authSkip').hidden = !(mode === 'setup' || cancellable);
  $('#authSkip').textContent = cancellable ? t('Anuluj') : t('Kontynuuj bez logowania');
  $('#authForgot').hidden = mode !== 'login';
  L.value = S.auth?.login || ''; P.value = ''; P2.value = ''; msg.textContent = '';
  box.hidden = false; (L.value ? P : L).focus();
  return new Promise((resolve) => {
    const done = (ok) => { box.hidden = true; form.onsubmit = null; resolve(ok); };
    $('#authSkip').onclick = () => { if (!cancellable) localStorage.setItem(SKIP_KEY, '1'); done(false); };
    $('#authForgot').onclick = async () => {
      if (!(await confirmDialog(t('Hasła nie da się odzyskać. Usunąć zaszyfrowane dane z tego urządzenia i utworzyć nowe konto? Wyniki losowań pobiorą się ponownie; zestawy, budżet i ustawienia zostaną utracone.')))) return;
      await store.clearAll(); auth.resetFailures(); localStorage.removeItem(SKIP_KEY); location.reload();
    };
    form.onsubmit = async (e) => {
      e.preventDefault(); msg.textContent = '';
      const wait = auth.lockoutRemaining();
      if (wait) { msg.textContent = t('Zbyt wiele prób. Spróbuj za {s} s.', { s: Math.ceil(wait / 1000) }); return; }
      $('#authSubmit').disabled = true;
      try {
        if (mode === 'setup') {
          const err = auth.checkNew(L.value, P.value, P2.value); if (err) throw new Error(t(err));
          await auth.createAccount(L.value, P.value);
          localStorage.removeItem(SKIP_KEY);
        } else if (mode === 'change') {
          const err = auth.checkNew(L.value, P2.value, P2.value); if (err) throw new Error(t(err));
          await auth.changePassword(L.value, P.value, P2.value);
        } else {
          try { await auth.login(L.value, P.value); } catch (er) { auth.recordFailure(); throw er; }
        }
        auth.resetFailures(); S.auth = await auth.getAuth(); done(true);
      } catch (er) { msg.textContent = t(er.message); } finally { $('#authSubmit').disabled = false; }
    };
  });
}
/** Brama przy starcie: logowanie, a przy pierwszym uruchomieniu – propozycja utworzenia konta. */
async function authGate() {
  S.auth = await auth.getAuth();
  if (S.auth) { while (!(await authScreen('login'))) { /* logowanie wymagane */ } return; }
  if (!localStorage.getItem(SKIP_KEY)) await authScreen('setup');
}
/** Po 5 minutach w tle aplikacja z kontem wymaga ponownego zalogowania. */
let hiddenAt = 0;
document.addEventListener('visibilitychange', () => {
  if (document.hidden) hiddenAt = Date.now();
  else if (S.auth && hiddenAt && Date.now() - hiddenAt > 5 * 60 * 1000) auth.logout();
});

// ---------- start ----------
async function load() {
  S.settings = { ...DEFAULT_SETTINGS, ...(await store.get('settings', {})) };
  S.settings.apiTemplate = migrateTemplate(S.settings.apiTemplate);
  S.draws = await store.get('draws', []);
  S.learning = await store.get('learning', null);
  S.favorites = await store.get('favorites', []);
  S.bets = await store.get('bets', []);
  S.wins = await store.get('wins', []);
  S.conflicts = await store.get('conflicts', []);
  applySettings();
}
async function init() {
  await authGate();
  await load();
  if (!S.auth) await lockGate();
  window.addEventListener('hashchange', route);
  window.addEventListener('online', badge); window.addEventListener('offline', badge);
  badge();
  await route();
  store.persist();
  if ('serviceWorker' in navigator && location.protocol === 'https:' || location.hostname === 'localhost' || location.hostname === '127.0.0.1') {
    navigator.serviceWorker?.register('sw.js').catch(() => {});
  }
  // automatyczna aktualizacja przy starcie (dane z repozytorium są aktualizowane po każdym losowaniu)
  if (navigator.onLine) sync(false).then((r) => { badge(); if (r?.inserted) route(); }).catch(() => {});
}
window.__eji = { S, sync, route }; // do testów E2E
init();

// Lokalny magazyn (IndexedDB). Wszystkie dane zostają na urządzeniu – brak konta i brak wysyłki danych finansowych.
const DB = 'eji', STORE = 'kv', VERSION = 1;
let dbp = null;
function open() {
  if (dbp) return dbp;
  dbp = new Promise((resolve, reject) => {
    const req = indexedDB.open(DB, VERSION);
    req.onupgradeneeded = () => req.result.createObjectStore(STORE);
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
  return dbp;
}
async function tx(mode, fn) {
  const db = await open();
  return new Promise((resolve, reject) => {
    const t = db.transaction(STORE, mode), s = t.objectStore(STORE);
    const r = fn(s);
    t.oncomplete = () => resolve(r && 'result' in r ? r.result : undefined);
    t.onerror = () => reject(t.error);
  });
}
// ---- szyfrowanie (logowanie): wartości zapisywane jako AES-256-GCM, klucz danych istnieje tylko w pamięci po zalogowaniu ----
const PLAIN = new Set(['auth']);
let dataKey = null;
export function setKey(k) { dataKey = k; }
export const hasKey = () => !!dataKey;
const te = new TextEncoder(), td = new TextDecoder();
async function seal(v) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, dataKey, te.encode(JSON.stringify(v)));
  return { __enc: 1, iv, ct: new Uint8Array(ct) };
}
async function open_(v) {
  if (!v || v.__enc !== 1) return v;
  if (!dataKey) throw new Error('Dane są zaszyfrowane – zaloguj się');
  const pt = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: v.iv }, dataKey, v.ct);
  return JSON.parse(td.decode(pt));
}
export const getRaw = (k, d = null) => tx('readonly', (s) => s.get(k)).then((v) => (v === undefined ? d : v));
export const setRaw = (k, v) => tx('readwrite', (s) => s.put(v, k));
export const get = async (k, d = null) => { const v = await getRaw(k); return v === null ? d : open_(v); };
export const set = async (k, v) => setRaw(k, dataKey && !PLAIN.has(k) ? await seal(v) : v);
export const del = (k) => tx('readwrite', (s) => s.delete(k));
export const keys = () => tx('readonly', (s) => s.getAllKeys());
/** Przepisuje wszystkie wartości nowym kluczem (null = bez szyfrowania). Wymaga dostępu do starego klucza. */
export async function rekeyAll(newKey) {
  const all = {};
  for (const k of await keys()) if (!PLAIN.has(k)) all[k] = await get(k);
  dataKey = newKey;
  for (const [k, v] of Object.entries(all)) await set(k, v);
}
export async function exportAll() {
  const out = {};
  for (const k of await keys()) if (!PLAIN.has(k)) out[k] = await get(k);
  return out;
}
export async function importAll(obj) {
  for (const [k, v] of Object.entries(obj)) if (!PLAIN.has(k)) await set(k, v);
}
export async function clearAll() { for (const k of await keys()) await del(k); }
/** Prośba o trwały magazyn (iOS/Safari może inaczej usuwać dane nieużywanych stron). */
export async function persist() { try { return await navigator.storage?.persist?.(); } catch { return false; } }

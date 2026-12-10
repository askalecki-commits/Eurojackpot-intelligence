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
export const get = (k, d = null) => tx('readonly', (s) => s.get(k)).then((v) => (v === undefined ? d : v));
export const set = (k, v) => tx('readwrite', (s) => s.put(v, k));
export const del = (k) => tx('readwrite', (s) => s.delete(k));
export const keys = () => tx('readonly', (s) => s.getAllKeys());
export async function exportAll() {
  const out = {};
  for (const k of await keys()) out[k] = await get(k);
  return out;
}
export async function importAll(obj) {
  for (const [k, v] of Object.entries(obj)) await set(k, v);
}
export async function clearAll() { for (const k of await keys()) await del(k); }
/** Prośba o trwały magazyn (iOS/Safari może inaczej usuwać dane nieużywanych stron). */
export async function persist() { try { return await navigator.storage?.persist?.(); } catch { return false; } }

// Logowanie lokalne: login + hasło. Hasło nie jest nigdzie zapisywane. Z hasła (PBKDF2-SHA-256, 310 000 iteracji,
// losowa sól) powstaje klucz, którym zaszyfrowany jest (AES-KW) losowy klucz danych AES-256-GCM. Wszystkie dane
// aplikacji w IndexedDB są szyfrowane kluczem danych – bez hasła nie da się ich odczytać, także z kopii przeglądarki.
// Uwaga: to ochrona danych na urządzeniu. Sama strona (kod i publiczne wyniki losowań) pozostaje publiczna.
import * as store from './store.js';

export const ITERATIONS = 310000;
export const MIN_PASSWORD = 8;
const te = new TextEncoder();
const b64 = (buf) => btoa(String.fromCharCode(...new Uint8Array(buf)));
const unb64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const norm = (login) => String(login || '').trim().toLowerCase();

async function kek(password, salt, iterations) {
  const base = await crypto.subtle.importKey('raw', te.encode(password), 'PBKDF2', false, ['deriveKey']);
  return crypto.subtle.deriveKey({ name: 'PBKDF2', salt, iterations, hash: 'SHA-256' }, base, { name: 'AES-KW', length: 256 }, false, ['wrapKey', 'unwrapKey']);
}
async function wrap(dataKey, password) {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const wrapped = await crypto.subtle.wrapKey('raw', dataKey, await kek(password, salt, ITERATIONS), 'AES-KW');
  return { salt: b64(salt), iterations: ITERATIONS, wrapped: b64(wrapped) };
}

export const getAuth = () => store.getRaw('auth', null);

export function checkNew(login, password, confirm) {
  if (norm(login).length < 3) return 'Login musi mieć co najmniej 3 znaki.';
  if (String(password).length < MIN_PASSWORD) return `Hasło musi mieć co najmniej ${MIN_PASSWORD} znaków.`;
  if (password !== confirm) return 'Hasła nie są takie same.';
  return null;
}

/** Tworzy konto i szyfruje wszystkie istniejące dane. */
export async function createAccount(login, password) {
  const dataKey = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, true, ['encrypt', 'decrypt']);
  await store.rekeyAll(dataKey);
  await store.setRaw('auth', { version: 1, login: String(login).trim(), createdAt: new Date().toISOString(), ...(await wrap(dataKey, password)) });
}

/** Logowanie: zwraca true lub zgłasza błąd (zły login/hasło). */
export async function login(loginName, password) {
  const a = await getAuth();
  if (!a) throw new Error('Brak konta');
  if (norm(loginName) !== norm(a.login)) throw new Error('Nieprawidłowy login lub hasło.');
  let dataKey;
  try {
    dataKey = await crypto.subtle.unwrapKey('raw', unb64(a.wrapped), await kek(password, unb64(a.salt), a.iterations), 'AES-KW',
      { name: 'AES-GCM', length: 256 }, true, ['encrypt', 'decrypt']);
  } catch { throw new Error('Nieprawidłowy login lub hasło.'); }
  store.setKey(dataKey);
  return true;
}

export async function changePassword(loginName, oldPassword, newPassword) {
  await login(loginName, oldPassword);
  const a = await getAuth();
  const dataKey = await currentKeyExport(a, oldPassword);
  await store.setRaw('auth', { ...a, ...(await wrap(dataKey, newPassword)), changedAt: new Date().toISOString() });
}
async function currentKeyExport(a, password) {
  return crypto.subtle.unwrapKey('raw', unb64(a.wrapped), await kek(password, unb64(a.salt), a.iterations), 'AES-KW',
    { name: 'AES-GCM', length: 256 }, true, ['encrypt', 'decrypt']);
}

/** Wyłącza logowanie: odszyfrowuje dane (wymaga zalogowania) i usuwa konto. */
export async function disable() {
  if (!store.hasKey()) throw new Error('Najpierw się zaloguj');
  await store.rekeyAll(null);
  await store.del('auth');
}

export function logout() { store.setKey(null); location.reload(); }

/** Ochrona przed zgadywaniem: po 5 błędach rosnące opóźnienie (30 s, 60 s, …). */
const FAIL_KEY = 'eji-auth-fails';
export function lockoutRemaining() {
  const f = JSON.parse(localStorage.getItem(FAIL_KEY) || '{"n":0,"t":0}');
  if (f.n < 5) return 0;
  const wait = 30000 * 2 ** Math.min(f.n - 5, 6);
  return Math.max(0, f.t + wait - Date.now());
}
export function recordFailure() {
  const f = JSON.parse(localStorage.getItem(FAIL_KEY) || '{"n":0,"t":0}');
  localStorage.setItem(FAIL_KEY, JSON.stringify({ n: f.n + 1, t: Date.now() }));
}
export const resetFailures = () => localStorage.removeItem(FAIL_KEY);

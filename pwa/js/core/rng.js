// Deterministyczny generator xoshiro128** (32-bit, szybki w JS) zasiewany SplitMix32.
// Deterministyczny seed zapewnia powtarzalność backtestów; generator produkcyjny zasiewany jest z crypto.getRandomValues.

function splitmix32(seed) {
  let s = seed >>> 0;
  return () => {
    s = (s + 0x9E3779B9) >>> 0;
    let z = s;
    z = Math.imul(z ^ (z >>> 16), 0x85EBCA6B) >>> 0;
    z = Math.imul(z ^ (z >>> 13), 0xC2B2AE35) >>> 0;
    return (z ^ (z >>> 16)) >>> 0;
  };
}

export class Rng {
  constructor(seed) {
    if (seed === undefined) seed = Rng.cryptoSeed();
    const sm = splitmix32(typeof seed === 'number' ? seed : hashString(String(seed)));
    this.s = [sm(), sm(), sm(), sm()];
    if (!(this.s[0] | this.s[1] | this.s[2] | this.s[3])) this.s[0] = 1;
  }
  static cryptoSeed() {
    const a = new Uint32Array(1);
    globalThis.crypto.getRandomValues(a);
    return a[0];
  }
  nextU32() {
    const s = this.s;
    const result = Math.imul(rotl(Math.imul(s[1], 5), 7), 9) >>> 0;
    const t = s[1] << 9;
    s[2] ^= s[0]; s[3] ^= s[1]; s[1] ^= s[2]; s[0] ^= s[3];
    s[2] ^= t;
    s[3] = rotl(s[3], 11);
    return result;
  }
  /** Liczba z [0, 1) z 53 bitami losowości. */
  next() { return ((this.nextU32() >>> 5) * 67108864 + (this.nextU32() >>> 6)) / 9007199254740992; }
  /** Liczba całkowita z [lo, hi] (bez obciążenia – metoda odrzucania). */
  int(lo, hi) {
    const range = hi - lo + 1;
    const limit = Math.floor(4294967296 / range) * range;
    let x;
    do { x = this.nextU32(); } while (x >= limit);
    return lo + (x % range);
  }
  bool() { return (this.nextU32() & 1) === 1; }
  pick(arr) { return arr[this.int(0, arr.length - 1)]; }
}

const rotl = (x, k) => ((x << k) | (x >>> (32 - k))) >>> 0;

/** Stabilny skrót FNV-1a (32-bit) – do wyprowadzania seedów z odcisków konfiguracji. */
export function hashString(str) {
  let h = 0x811c9dc5;
  for (let i = 0; i < str.length; i++) { h ^= str.charCodeAt(i); h = Math.imul(h, 0x01000193) >>> 0; }
  return h >>> 0;
}

/** k różnych liczb z 1..n (częściowy Fisher–Yates), posortowane. */
export function uniformSubset(k, n, rng) {
  const pool = Array.from({ length: n }, (_, i) => i + 1);
  for (let i = 0; i < k; i++) {
    const j = rng.int(i, n - 1);
    [pool[i], pool[j]] = [pool[j], pool[i]];
  }
  return pool.slice(0, k).sort((a, b) => a - b);
}

/**
 * Ważone losowanie bez zwracania. weights[i] dotyczy liczby i+1.
 * excluded / forced: Set liczb. Zwraca posortowaną tablicę albo null, gdy się nie da.
 */
export function weightedSubset(k, weights, rng, excluded = new Set(), forced = new Set()) {
  const chosen = new Set([...forced].filter((x) => x >= 1 && x <= weights.length && !excluded.has(x)));
  if (chosen.size > k) return null;
  const w = weights.map((x, i) => (excluded.has(i + 1) || chosen.has(i + 1) ? 0 : Math.max(0, Number.isFinite(x) ? x : 0)));
  while (chosen.size < k) {
    let total = w.reduce((a, b) => a + b, 0);
    if (total <= 0) {
      for (let i = 0; i < w.length; i++) if (!excluded.has(i + 1) && !chosen.has(i + 1)) w[i] = 1;
      total = w.reduce((a, b) => a + b, 0);
      if (total <= 0) return null;
    }
    let r = rng.next() * total;
    let pick = -1;
    for (let i = 0; i < w.length; i++) {
      if (w[i] <= 0) continue;
      r -= w[i];
      if (r < 0) { pick = i; break; }
    }
    if (pick < 0) pick = w.findLastIndex((x) => x > 0);
    if (pick < 0) return null;
    chosen.add(pick + 1);
    w[pick] = 0;
  }
  return [...chosen].sort((a, b) => a - b);
}

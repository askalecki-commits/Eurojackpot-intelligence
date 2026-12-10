// Rejestr prognoz zapisywanych PRZED losowaniem – łańcuch skrótów SHA-256 (append-only).
// Każda modyfikacja historycznej prognozy łamie łańcuch i jest wykrywana przy weryfikacji.
import { drawInstant, rulesById, tierOf, CURRENT } from './rules.js';
import { brierMain, uniformDist } from './models.js';

// ---- SHA-256 (synchroniczne, działa identycznie w przeglądarce i Node) ----
const K = new Uint32Array([0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]);
export function sha256Hex(str) {
  const bytes = new TextEncoder().encode(str);
  const l = bytes.length, nBlocks = ((l + 9 + 63) >> 6);
  const buf = new Uint8Array(nBlocks * 64);
  buf.set(bytes); buf[l] = 0x80;
  const bitLen = l * 8, dv = new DataView(buf.buffer);
  dv.setUint32(buf.length - 8, Math.floor(bitLen / 4294967296)); dv.setUint32(buf.length - 4, bitLen >>> 0);
  const H = new Uint32Array([0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
  const W = new Uint32Array(64);
  const rotr = (x, n) => (x >>> n) | (x << (32 - n));
  for (let b = 0; b < nBlocks; b++) {
    for (let i = 0; i < 16; i++) W[i] = dv.getUint32(b * 64 + i * 4);
    for (let i = 16; i < 64; i++) {
      const s0 = rotr(W[i - 15], 7) ^ rotr(W[i - 15], 18) ^ (W[i - 15] >>> 3), s1 = rotr(W[i - 2], 17) ^ rotr(W[i - 2], 19) ^ (W[i - 2] >>> 10);
      W[i] = (W[i - 16] + s0 + W[i - 7] + s1) >>> 0;
    }
    let [a, bb, c, d, e, f, g, h] = H;
    for (let i = 0; i < 64; i++) {
      const S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25), ch = (e & f) ^ (~e & g), t1 = (h + S1 + ch + K[i] + W[i]) >>> 0;
      const S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22), maj = (a & bb) ^ (a & c) ^ (bb & c), t2 = (S0 + maj) >>> 0;
      h = g; g = f; f = e; e = (d + t1) >>> 0; d = c; c = bb; bb = a; a = (t1 + t2) >>> 0;
    }
    H[0] += a; H[1] += bb; H[2] += c; H[3] += d; H[4] += e; H[5] += f; H[6] += g; H[7] += h;
  }
  return [...H].map((x) => x.toString(16).padStart(8, '0')).join('');
}

export const GENESIS = '0'.repeat(64);
const r5 = (x) => Math.round(x * 1e6) / 1e6;

export function payload(r) {
  return [r.id, r.sequence, r.createdAt, r.targetDay, r.modelVersionId, r.fingerprint, r.family,
    r.tickets.map((t) => t.main.join(',') + '+' + t.euro.join(',')).join(';'),
    r.distMain.map((x) => x.toFixed(6)).join(','), r.distEuro.map((x) => x.toFixed(6)).join(','), r.origin, r.previousHash].join('|');
}

export function uuid() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  const b = new Uint8Array(16); globalThis.crypto.getRandomValues(b);
  b[6] = (b[6] & 0x0f) | 0x40; b[8] = (b[8] & 0x3f) | 0x80;
  const h = [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

/** Dodaje rekord. Odrzuca prognozy dla losowań, które już się odbyły (nie da się prognozować wstecz). */
export function appendPrediction(chain, { targetDay, modelVersionId, config, fingerprint, tickets, dist, origin = 'auto', now = new Date() }) {
  if (now >= drawInstant(targetDay)) throw new Error(`Losowanie ${targetDay} już się odbyło – nie można zapisać prognozy wstecz`);
  const prev = chain.length ? chain[chain.length - 1] : null;
  const rec = {
    id: uuid(), sequence: (prev?.sequence || 0) + 1, createdAt: new Date(Math.floor(now.getTime() / 1000) * 1000).toISOString(), targetDay,
    modelVersionId, fingerprint, family: config.family, tickets: tickets.map((t) => ({ main: [...t.main], euro: [...t.euro] })),
    distMain: dist.main.map(r5), distEuro: dist.euro.map(r5), origin, previousHash: prev?.hash || GENESIS,
  };
  rec.hash = sha256Hex(payload(rec));
  return rec;
}

/** Weryfikacja integralności całego łańcucha. Zwraca listę błędów (pusta = nienaruszony). */
export function verifyChain(chain) {
  const errors = [];
  let prev = GENESIS;
  chain.forEach((r, i) => {
    if (r.sequence !== i + 1 || r.previousHash !== prev) errors.push(`Przerwany łańcuch przy rekordzie #${r.sequence}`);
    if (sha256Hex(payload(r)) !== r.hash) errors.push(`Rekord #${r.sequence} został zmodyfikowany (niezgodny skrót)`);
    if (new Date(r.createdAt) >= drawInstant(r.targetDay)) errors.push(`Rekord #${r.sequence} utworzono po losowaniu`);
    prev = r.hash;
  });
  return errors;
}

export function evaluatePrediction(r, draw) {
  if (r.targetDay !== draw.date) return null;
  const rules = rulesById(draw.ruleSetId) || CURRENT;
  const tm = new Set(draw.main), te = new Set(draw.euro);
  const hits = r.tickets.map((t) => ({ main: t.main.filter((x) => tm.has(x)).length, euro: t.euro.filter((x) => te.has(x)).length }));
  const tiersHit = hits.map((h) => tierOf(h.main, h.euro)).filter((t) => t > 0);
  const dist = { main: r.distMain, euro: r.distEuro };
  return {
    predictionId: r.id, modelVersionId: r.modelVersionId, family: r.family, targetDay: draw.date,
    mainHits: hits.map((h) => h.main), euroHits: hits.map((h) => h.euro), bestTier: tiersHit.length ? Math.min(...tiersHit) : null,
    brier: brierMain(dist, draw), brierUniform: brierMain(uniformDist(rules), draw),
    meanMainHits: hits.length ? hits.reduce((a, h) => a + h.main, 0) / hits.length : 0,
    probOfHits: draw.main.map((x) => r.distMain[x - 1]),
  };
}

// Funkcje numeryczne – port 1:1 z EJCore (Swift) i ej_analytics/swift_port.py.
// Zgodność trzech implementacji sprawdza test tests/core/golden.test.mjs (wartości referencyjne z Pythona/SciPy).

const LANCZOS = [0.99999999999980993, 676.5203681218851, -1259.1392167224028, 771.32342877765313,
  -176.61502916214059, 12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6, 1.5056327351493116e-7];

export function lnGamma(x) {
  if (x < 0.5) return Math.log(Math.PI / Math.abs(Math.sin(Math.PI * x))) - lnGamma(1 - x);
  const xx = x - 1;
  let a = LANCZOS[0];
  const t = xx + 7.5;
  for (let i = 1; i < 9; i++) a += LANCZOS[i] / (xx + i);
  return 0.5 * Math.log(2 * Math.PI) + (xx + 0.5) * Math.log(t) - t + Math.log(a);
}

function gammaSeries(a, x) {
  let ap = a, s = 1 / a, d = s;
  for (let i = 0; i < 10000; i++) {
    ap += 1; d *= x / ap; s += d;
    if (Math.abs(d) < Math.abs(s) * 1e-15) break;
  }
  return s * Math.exp(-x + a * Math.log(x) - lnGamma(a));
}

function gammaCF(a, x) {
  const fpmin = 1e-300;
  let b = x + 1 - a, c = 1 / fpmin, d = 1 / b, h = d;
  for (let i = 1; i < 10000; i++) {
    const an = -i * (i - a);
    b += 2;
    d = an * d + b; if (Math.abs(d) < fpmin) d = fpmin;
    c = b + an / c; if (Math.abs(c) < fpmin) c = fpmin;
    d = 1 / d;
    const dl = d * c;
    h *= dl;
    if (Math.abs(dl - 1) < 1e-15) break;
  }
  return Math.exp(-x + a * Math.log(x) - lnGamma(a)) * h;
}

/** Regularyzowana górna niekompletna funkcja gamma Q(a, x). */
export function gammaQ(a, x) {
  if (x <= 0) return 1;
  return x < a + 1 ? 1 - gammaSeries(a, x) : gammaCF(a, x);
}

export const chiSquareSF = (x, df) => gammaQ(df / 2, x / 2);

export function erfc(x) {
  // Numerical Recipes erfc (Chebyshev), błąd względny < 1.2e-7 – wystarczający dla wartości p; do kwantyli używamy Acklama.
  const z = Math.abs(x), t = 1 / (1 + 0.5 * z);
  const r = t * Math.exp(-z * z - 1.26551223 + t * (1.00002368 + t * (0.37409196 + t * (0.09678418 + t * (-0.18628806 +
    t * (0.27886807 + t * (-1.13520398 + t * (1.48851587 + t * (-0.82215223 + t * 0.17087277)))))))));
  return x >= 0 ? r : 2 - r;
}

export const normalCDF = (z) => 0.5 * erfc(-z / Math.SQRT2);
export const twoSidedNormalP = (z) => Math.min(1, 2 * (1 - normalCDF(Math.abs(z))));

export function normalQuantile(p) {
  const a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00];
  const b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01, -1.328068155288572e+01];
  const c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00];
  const d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00];
  const pl = 0.02425;
  if (p <= 0) return -Infinity;
  if (p >= 1) return Infinity;
  if (p < pl) {
    const q = Math.sqrt(-2 * Math.log(p));
    return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
  }
  if (p <= 1 - pl) {
    const q = p - 0.5, r = q * q;
    return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q / (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1);
  }
  const q = Math.sqrt(-2 * Math.log(1 - p));
  return -(((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
}

function betaCF(x, a, b) {
  const fpmin = 1e-300, qab = a + b, qap = a + 1, qam = a - 1;
  let c = 1, d = 1 - qab * x / qap;
  if (Math.abs(d) < fpmin) d = fpmin;
  d = 1 / d;
  let h = d;
  for (let m = 1; m <= 10000; m++) {
    const m2 = 2 * m;
    let aa = m * (b - m) * x / ((qam + m2) * (a + m2));
    d = 1 + aa * d; if (Math.abs(d) < fpmin) d = fpmin;
    c = 1 + aa / c; if (Math.abs(c) < fpmin) c = fpmin;
    d = 1 / d; h *= d * c;
    aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2));
    d = 1 + aa * d; if (Math.abs(d) < fpmin) d = fpmin;
    c = 1 + aa / c; if (Math.abs(c) < fpmin) c = fpmin;
    d = 1 / d;
    const dl = d * c;
    h *= dl;
    if (Math.abs(dl - 1) < 1e-15) break;
  }
  return h;
}

export function incBeta(x, a, b) {
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  const lbeta = lnGamma(a + b) - lnGamma(a) - lnGamma(b);
  const front = Math.exp(Math.log(x) * a + Math.log(1 - x) * b + lbeta);
  if (x < (a + 1) / (a + b + 2)) return front * betaCF(x, a, b) / a;
  return 1 - front * betaCF(1 - x, b, a) / b;
}

export const studentTTwoSidedP = (t, df) => Math.min(1, incBeta(df / (df + t * t), df / 2, 0.5));

/** Jednostronna wartość p dla H1: średnia różnic < 0 (model lepszy = niższy Brier). */
export function pairedOneSidedP(diffs) {
  const n = diffs.length;
  if (n <= 2) return 0.5;
  const m = mean(diffs), s = sd(diffs);
  if (s <= 1e-15) return Math.abs(m) < 1e-15 ? 1 : (m < 0 ? 0 : 1);
  const t = m / (s / Math.sqrt(n));
  const two = studentTTwoSidedP(t, n - 1);
  return t < 0 ? two / 2 : 1 - two / 2;
}

// ---------- Kombinatoryka ----------
export function choose(n, k) {
  if (k < 0 || k > n) return 0;
  k = Math.min(k, n - k);
  let r = 1;
  for (let i = 1; i <= k; i++) r = r * (n - k + i) / i;
  return Math.round(r);
}
export const hypergeometric = (k, N, K, n) => choose(K, k) * choose(N - K, n - k) / choose(N, n);

// ---------- Statystyka opisowa ----------
export const sum = (xs) => xs.reduce((a, b) => a + b, 0);
export const mean = (xs) => (xs.length ? sum(xs) / xs.length : 0);
export function sd(xs) {
  if (xs.length < 2) return 0;
  const m = mean(xs);
  return Math.sqrt(xs.reduce((a, x) => a + (x - m) * (x - m), 0) / (xs.length - 1));
}
export function quantile(xs, q) {
  if (!xs.length) return 0;
  const s = [...xs].sort((a, b) => a - b);
  const pos = (s.length - 1) * q, lo = Math.floor(pos), hi = Math.ceil(pos);
  return s[lo] + (s[hi] - s[lo]) * (pos - lo);
}
export function meanCI(xs, level = 0.95) {
  const m = mean(xs);
  if (xs.length < 2) return { lower: m, upper: m, level };
  const z = normalQuantile(1 - (1 - level) / 2), se = sd(xs) / Math.sqrt(xs.length);
  return { lower: m - z * se, upper: m + z * se, level };
}
/** Przedział Wilsona dla proporcji. */
export function wilson(successes, trials, level = 0.95) {
  if (trials <= 0) return { lower: 0, upper: 0, level };
  const z = normalQuantile(1 - (1 - level) / 2), n = trials, p = successes / n;
  const den = 1 + z * z / n, center = (p + z * z / (2 * n)) / den;
  const half = z * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / den;
  return { lower: Math.max(0, center - half), upper: Math.min(1, center + half), level };
}
export function autocorrelation(xs, lag) {
  const n = xs.length;
  if (n <= lag + 1) return 0;
  const m = mean(xs);
  let num = 0, den = 0;
  for (let i = 0; i < n; i++) den += (xs[i] - m) ** 2;
  for (let i = lag; i < n; i++) num += (xs[i] - m) * (xs[i - lag] - m);
  return den > 0 ? num / den : 0;
}

// ---------- Korekty wielokrotnego testowania ----------
export function holm(p) {
  const m = p.length, order = p.map((_, i) => i).sort((a, b) => p[a] - p[b]);
  const adj = new Array(m).fill(0);
  let running = 0;
  order.forEach((i, rank) => { running = Math.max(running, Math.min(1, (m - rank) * p[i])); adj[i] = running; });
  return adj;
}
export function benjaminiHochberg(p) {
  const m = p.length, order = p.map((_, i) => i).sort((a, b) => p[a] - p[b]);
  const adj = new Array(m).fill(0);
  let running = 1;
  for (let rank = m - 1; rank >= 0; rank--) {
    const i = order[rank];
    running = Math.min(running, Math.min(1, p[i] * m / (rank + 1)));
    adj[i] = running;
  }
  return adj;
}
export const bonferroni = (p) => p.map((x) => Math.min(1, x * p.length));

export function poissonTwoSided(k, lambda) {
  if (lambda <= 0) return k === 0 ? 1 : 0;
  const pmf = (i) => Math.exp(i * Math.log(lambda) - lambda - lnGamma(i + 1));
  const pk = pmf(k);
  let total = 0;
  const upper = Math.max(Math.floor(lambda + 12 * Math.sqrt(lambda) + 20), k + 1);
  for (let i = 0; i <= upper; i++) { const pi = pmf(i); if (pi <= pk * (1 + 1e-7)) total += pi; }
  return Math.min(1, total);
}

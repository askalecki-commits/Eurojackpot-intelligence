// Lekkie wykresy SVG/Canvas bez zewnętrznych bibliotek (działają offline).
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

/** Wykres słupkowy z opcjonalną linią oczekiwaną i przedziałami. */
export function bars(values, { labels = [], expected = null, lo = null, hi = null, height = 160, color = 'var(--gold)', highlight = null, title = '' } = {}) {
  const W = 600, H = height, pad = 22, n = values.length;
  const max = Math.max(...values, expected ?? 0, ...(hi || [0])) * 1.08 || 1;
  const bw = (W - pad * 2) / n;
  const y = (v) => H - pad - (v / max) * (H - pad * 2);
  let s = `<svg class="chart" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(title)}">`;
  values.forEach((v, i) => {
    const x = pad + i * bw;
    s += `<rect x="${x + bw * 0.12}" y="${y(v)}" width="${bw * 0.76}" height="${Math.max(0, H - pad - y(v))}" rx="2" fill="${highlight && highlight(i) ? 'var(--ok)' : color}"><title>${esc((labels[i] ?? i) + ': ' + (Math.round(v * 1000) / 1000))}</title></rect>`;
    if (lo && hi) s += `<line x1="${x + bw / 2}" x2="${x + bw / 2}" y1="${y(lo[i])}" y2="${y(hi[i])}" stroke="var(--muted)" stroke-width="1"/>`;
    if (labels[i] !== undefined && (n <= 15 || i % Math.ceil(n / 15) === 0)) s += `<text x="${x + bw / 2}" y="${H - 6}" text-anchor="middle">${esc(labels[i])}</text>`;
  });
  if (expected !== null) s += `<line x1="${pad}" x2="${W - pad}" y1="${y(expected)}" y2="${y(expected)}" stroke="var(--text)" stroke-dasharray="4 3" stroke-width="1"/><text x="${W - pad}" y="${y(expected) - 3}" text-anchor="end">oczekiwane</text>`;
  return s + '</svg>';
}

/** Wykres liniowy (jedna lub kilka serii) z poziomą linią odniesienia. */
export function lines(series, { ref = null, height = 160, title = '', colors = ['var(--gold)', 'var(--ok)', '#6fa8ff', '#e08ad6', '#ff9f6b'] } = {}) {
  const W = 600, H = height, pad = 24;
  const all = series.flatMap((s) => s.values).concat(ref !== null ? [ref] : []);
  if (!all.length) return '';
  let min = Math.min(...all), max = Math.max(...all);
  if (max - min < 1e-9) { max += 1e-3; min -= 1e-3; }
  const n = Math.max(...series.map((s) => s.values.length));
  const x = (i) => pad + (i / Math.max(1, n - 1)) * (W - pad * 2), y = (v) => H - pad - ((v - min) / (max - min)) * (H - pad * 2);
  let s = `<svg class="chart" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(title)}">`;
  if (ref !== null) s += `<line x1="${pad}" x2="${W - pad}" y1="${y(ref)}" y2="${y(ref)}" stroke="var(--text)" stroke-dasharray="4 3"/>`;
  series.forEach((ser, k) => {
    s += `<polyline fill="none" stroke="${colors[k % colors.length]}" stroke-width="2" points="${ser.values.map((v, i) => `${x(i).toFixed(1)},${y(v).toFixed(1)}`).join(' ')}"/>`;
  });
  s += `<text x="${pad}" y="12">${esc(max.toPrecision(4))}</text><text x="${pad}" y="${H - 6}">${esc(min.toPrecision(4))}</text>`;
  s += '</svg>';
  const legend = series.length > 1 || ref !== null ? `<div class="row small muted">${series.map((ser, k) => `<span><span style="color:${colors[k % colors.length]}">■</span> ${esc(ser.name)}</span>`).join('')}${ref !== null ? '<span>- - odniesienie (losowy)</span>' : ''}</div>` : '';
  return s + legend;
}

/** Interaktywna mapa ciepła współwystępowania (Canvas). Dotknięcie pokazuje parę i liczbę. */
export function heatmap(canvas, matrix, expected, onPick) {
  const K = matrix.length - 1, dpr = window.devicePixelRatio || 1, size = canvas.clientWidth || 340;
  canvas.width = size * dpr; canvas.height = size * dpr; canvas.style.height = size + 'px';
  const ctx = canvas.getContext('2d'); ctx.scale(dpr, dpr);
  const cell = size / K;
  let max = 0; for (let a = 1; a <= K; a++) for (let b = 1; b <= K; b++) if (a !== b) max = Math.max(max, Math.abs(matrix[a][b] - expected));
  for (let a = 1; a <= K; a++) for (let b = 1; b <= K; b++) {
    if (a === b) { ctx.fillStyle = '#222b3d'; } else {
      const d = (matrix[a][b] - expected) / (max || 1);
      ctx.fillStyle = d >= 0 ? `rgba(201,162,39,${0.12 + 0.88 * d})` : `rgba(90,140,224,${0.12 + 0.88 * -d})`;
    }
    ctx.fillRect((b - 1) * cell, (a - 1) * cell, cell + 0.5, cell + 0.5);
  }
  canvas.onclick = (ev) => {
    const r = canvas.getBoundingClientRect();
    const b = Math.floor((ev.clientX - r.left) / cell) + 1, a = Math.floor((ev.clientY - r.top) / cell) + 1;
    if (a >= 1 && b >= 1 && a <= K && b <= K && a !== b) onPick(a, b, matrix[a][b]);
  };
}

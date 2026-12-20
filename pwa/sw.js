// Service worker: aplikacja działa offline. Pliki aplikacji – cache-first (wersjonowany),
// dane wyników (data/*.json) – network-first z kopią offline.
const VERSION = 'eji-v1.0.0';
const ASSETS = ['./', 'index.html', 'manifest.webmanifest', 'css/app.css', 'js/app.js', 'js/store.js', 'js/auth.js', 'js/i18n.js', 'js/charts.js', 'js/worker.js', 'js/demo.js',
  'js/core/math.js', 'js/core/rng.js', 'js/core/rules.js', 'js/core/data.js', 'js/core/stats.js', 'js/core/models.js', 'js/core/backtest.js',
  'js/core/generator.js', 'js/core/montecarlo.js', 'js/core/ledger.js', 'js/core/learning.js', 'js/core/budget.js',
  'icons/icon-192.png', 'icons/icon-512.png', 'icons/apple-touch-icon.png'];
self.addEventListener('install', (e) => { e.waitUntil(caches.open(VERSION).then((c) => c.addAll(ASSETS)).then(() => self.skipWaiting())); });
self.addEventListener('activate', (e) => { e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== VERSION).map((k) => caches.delete(k)))).then(() => self.clients.claim())); });
self.addEventListener('fetch', (e) => {
  const url = new URL(e.request.url);
  if (e.request.method !== 'GET' || url.origin !== location.origin) return;
  if (url.pathname.includes('/data/')) {
    e.respondWith(fetch(e.request).then((r) => { const copy = r.clone(); caches.open(VERSION).then((c) => c.put(e.request, copy)); return r; }).catch(() => caches.match(e.request)));
    return;
  }
  e.respondWith(caches.match(e.request, { ignoreSearch: true }).then((hit) => hit || fetch(e.request)));
});

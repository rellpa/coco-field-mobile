// Service worker COCO (PWA). Template: __VERSION__/__FILES__ diisi tool/build_web.sh.
//
// Aturan:
// - File app (shell) di-precache saat install → app bisa dibuka tanpa sinyal.
// - Request ke API (/api/...) TIDAK dicache SW: data kerja & draft disimpan app
//   sendiri di IndexedDB, kiriman harus selalu ke server asli.
// - Tile peta (OSM / Esri) yang PERNAH dilihat disimpan di cache terpisah
//   'coco-tiles' (maks TILE_MAX, yang lama dibuang) supaya peta area kerja tetap
//   tampil tanpa sinyal. Tidak ada unduh massal (kebijakan pemakaian tile OSM).
// - "Simpan peta area ini" (hanya Esri): app memanggil URL tile + ?coco_save=1;
//   SW mengunduh tile asli (tanpa penanda) dan menyimpannya di 'coco-tiles-saved'
//   (tidak ikut dibuang bergulir). Saat tampil, kedua cache diperiksa.
// - Navigasi (buka app) → index.html dari cache bila offline.
// - Versi baru: cache lama dihapus saat activate; app memakai versi baru pada
//   pembukaan berikutnya (tidak memaksa reload di tengah mengisi form).
const CACHE = 'coco-shell-__VERSION__';
const FILES = __FILES__;
const TILES = 'coco-tiles';
const TILE_MAX = 3000;
const SAVED = 'coco-tiles-saved';
const TILE_HOSTS = ['tile.openstreetmap.org', 'server.arcgisonline.com'];

async function trimTiles(c) {
  const keys = await c.keys();
  for (let i = 0; i < keys.length - TILE_MAX; i++) await c.delete(keys[i]);
}

// Kunci cache = URL tile tanpa query (supaya cocok untuk peta & simpan area).
function tileKey(url) { return url.origin + url.pathname; }

async function tile(req, url) {
  const key = tileKey(url);
  const saved = await caches.open(SAVED);
  if (url.searchParams.has('coco_save')) {
    if (await saved.match(key)) return new Response('', { status: 200 });
    const res = await fetch(key, { mode: 'cors' });
    if (res.ok) await saved.put(key, res.clone());
    return res;
  }
  const hit = (await saved.match(key)) || (await caches.match(key, { cacheName: TILES }));
  if (hit) return hit;
  const res = await fetch(req);
  if (res.ok) { const c = await caches.open(TILES); await c.put(key, res.clone()); trimTiles(c); }
  return res;
}

self.addEventListener('install', (e) => {
  // `cache: 'reload'` wajib: dengan addAll() biasa, respons bisa diambil dari HTTP-cache lama
  // (nama file aset/font tidak ber-hash, mis. MaterialIcons-Regular.otf) sehingga cache versi baru
  // justru menyimpan berkas lama → ikon yang baru dipakai hilang sampai user membersihkan cache.
  e.waitUntil((async () => {
    const c = await caches.open(CACHE);
    for (const u of FILES) {
      try { await c.put(u, await fetch(u, { cache: 'reload' })); } catch (_) { /* file hilang → jangan gagalkan install */ }
    }
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', (e) => {
  e.waitUntil((async () => {
    for (const k of await caches.keys()) {
      if (k.startsWith('coco-shell-') && k !== CACHE) await caches.delete(k);
    }
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (TILE_HOSTS.includes(url.hostname)) { e.respondWith(tile(req, url)); return; }
  if (url.origin !== self.location.origin) return;      // origin lain → langsung jaringan
  if (url.pathname.includes('/api/')) return;
  if (req.mode === 'navigate') {
    e.respondWith(fetch(req).catch(() => caches.match('./index.html', { ignoreSearch: true })
        .then((r) => r || caches.match('./'))));
    return;
  }
  e.respondWith(caches.match(req, { ignoreSearch: true }).then((r) => r || fetch(req)));
});

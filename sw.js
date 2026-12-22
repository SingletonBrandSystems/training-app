// Offline support: the app opens without a connection.
// Pages: network first (so updates arrive), cached copy when offline.
// Pictures, icons and fonts: cached copy first.
const C = 'train-v2';
const CORE = ['./', 'index.html', 'manifest.json', 'icon-180.png', 'icon-192.png', 'icon-512.png',
  ...['birddog','bridge','calfhold','curl','curlhold','dbbench','exrot','lateral','longbridge','pails','pushdown',
      'pushuphold','sideplank','soleus','treadmill','wallsit'].flatMap(n => [`img/f-${n}.png`, `img/m-${n}.png`]),
  ...['toelift','toespread','spreaders'].map(n => `img/x-${n}.png`)];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(C).then(c => c.addAll(CORE)).then(() => self.skipWaiting()));
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== C).map(k => caches.delete(k))))
    .then(() => self.clients.claim()));
});
self.addEventListener('fetch', e => {
  const r = e.request;
  if (r.method !== 'GET') return;
  const u = new URL(r.url);
  if (u.hostname.includes('script.google')) return;
  const page = r.mode === 'navigate' || (u.origin === location.origin && u.pathname.endsWith('/index.html'));
  if (page) {
    if (u.searchParams.has('u')) return; // the app's own update check goes straight to the network
    e.respondWith(fetch(r).then(res => {
      if (res.ok) { const cp = res.clone(); caches.open(C).then(c => c.put('index.html', cp)); }
      return res;
    }).catch(() => caches.match('index.html')));
    return;
  }
  const mine = u.origin === location.origin;
  const font = /fonts\.(googleapis|gstatic)\.com$/.test(u.hostname);
  if (!mine && !font) return;
  e.respondWith(caches.match(r).then(hit => hit || fetch(r).then(res => {
    if (res.ok || res.type === 'opaque') { const cp = res.clone(); caches.open(C).then(c => c.put(r, cp)); }
    return res;
  })));
});

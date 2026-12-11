'use strict';

// Permet d'ouvrir l'application sans internet. Les données (ventes, stock…) ne passent
// pas par ici : Firestore les garde lui-même sur l'appareil.
const CACHE = 'boutiques-v1';

// Sur un réseau lent, on se contente du cache après ce délai.
const NETWORK_TIMEOUT_MS = 5000;

const ROOT = new URL('./', self.location).href;

/** Fichiers versionnés dans leur adresse : ils ne changent jamais. */
function isImmutable(url) {
  return (url.hostname === 'www.gstatic.com' && url.pathname.startsWith('/firebasejs/')) ||
      url.hostname === 'fonts.gstatic.com';
}

/** Fichiers de l'application ; /__/ est réservé par Firebase Hosting. */
function isAppFile(url) {
  return url.origin === self.location.origin && !url.pathname.startsWith('/__/') &&
      !url.pathname.endsWith('/service_worker.js');
}

async function store(key, response) {
  if (!response.ok) return;
  const cache = await caches.open(CACHE);
  await cache.put(key, response);
}

self.addEventListener('install', (event) => {
  self.skipWaiting();
  event.waitUntil(fetch(ROOT).then((r) => store(ROOT, r)));
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const names = await caches.keys();
    await Promise.all(names.filter((n) => n.startsWith('boutiques-') && n !== CACHE).map((n) => caches.delete(n)));
    await self.clients.claim();
  })());
});

self.addEventListener('message', (event) => {
  if (event.data?.type !== 'cache') return;
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    const urls = [...new Set(event.data.urls)].filter((u) => isAppFile(new URL(u)) || isImmutable(new URL(u)));
    await Promise.allSettled(urls.map(async (u) => {
      if (!(await cache.match(u))) await store(u, await fetch(u));
    }));
  })());
});

self.addEventListener('fetch', (event) => {
  const {request} = event;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (isImmutable(url)) {
    event.respondWith(cacheFirst(request));
  } else if (isAppFile(url)) {
    // Toutes les pages sont servies par le même index.html.
    event.respondWith(networkFirst(event, request.mode === 'navigate' ? ROOT : request.url));
  }
});

async function cacheFirst(request) {
  const cached = await caches.match(request.url);
  if (cached) return cached;
  const response = await fetch(request);
  // Une réponse opaque (status 0) n'est pas vérifiable : store() l'ignore.
  await store(request.url, response.clone());
  return response;
}

/** La dernière version quand il y a du réseau, sinon celle gardée sur l'appareil. */
async function networkFirst(event, key) {
  const network = fetch(event.request).then((response) => {
    event.waitUntil(store(key, response.clone()));
    return response;
  });
  // La mise à jour du cache continue même si on a déjà répondu avec l'ancienne version.
  event.waitUntil(network.catch(() => {}));

  const cached = await caches.match(key);
  if (!cached) return network;
  const timeout = new Promise((resolve) => setTimeout(() => resolve(cached), NETWORK_TIMEOUT_MS));
  return Promise.race([network.catch(() => cached), timeout]);
}

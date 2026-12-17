'use strict';
// PWA service worker for the Flutter app, which owns the scope "/".
// The same origin also serves other sites that must never be touched by it: the admin console (/admin/), the help
// centre (/about/, a separate Worker), the API (/api/) and the public pages (/welcome/, /status/). Requests to those
// paths are not intercepted at all (no respondWith), so they behave as if no service worker existed, and a navigation
// to them is never answered with the app shell.

const CACHE = 'unicou-v1';
const EXCLUDED = ['/about', '/admin', '/api', '/welcome', '/status'];

function isExcluded(pathname) {
  return EXCLUDED.some((p) => pathname === p || pathname.startsWith(p + '/'));
}

self.addEventListener('install', () => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      for (const key of await caches.keys()) {
        if (key !== CACHE) await caches.delete(key);
      }
      await self.clients.claim();
    })()
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin || isExcluded(url.pathname)) return;
  // Range requests (media) and the service worker script itself go straight to the network.
  if (req.headers.has('range') || url.pathname.endsWith('/sw.js')) return;

  event.respondWith(
    (async () => {
      const cache = await caches.open(CACHE);
      try {
        // Network first: a deploy is picked up at once; the cache only answers when the network does not.
        const res = await fetch(req);
        if (res.ok && res.type === 'basic') cache.put(req, res.clone());
        return res;
      } catch (e) {
        const hit = (await cache.match(req)) || (req.mode === 'navigate' ? await cache.match('/') : undefined);
        if (hit) return hit;
        throw e;
      }
    })()
  );
});

'use strict';
// PWA service worker for the Flutter app, which owns the scope "/".
// The same origin also serves other sites that must never be touched by it: the admin console (/admin/), the help
// centre (/about/, a separate Worker), the API (/api/), the status page (/status/), the old address of the page about UniCou (/welcome/, a redirect to the help centre), the help centre's
// demo (/demo/, its own build of the App), the MCP server's sign-in pages (/mcp/, which must never end up in the cache) and the way back from CycleUni's sign-in (/auth/callback). Requests to those paths are not intercepted at all (no respondWith), so
// they behave as if no service worker existed, and a navigation to them is never answered with the app shell.

//
// Web push (FCM web, docs/runbook-push.md §8): this worker is also the one FCM subscribes with, so it shows the
// notification itself. The Firebase SDK is not loaded here, so a push that arrives while a page is in front is
// handed to that page in the shape the SDK's `onMessage` expects, and a tap focuses the app or opens it at the route.

const CACHE = 'unicou-v2';
// Big files that hardly ever change (the CanvasKit engine, the CJK fonts, icons): answered from the cache at once and
// refreshed in the background, so a visit does not download ~9 MB again. The app code itself stays network first.
const STATIC_PREFIXES = ['/canvaskit/', '/assets/', '/icons/'];
const EXCLUDED = ['/about', '/admin', '/api', '/welcome', '/status', '/demo', '/mcp', '/auth'];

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

  if (STATIC_PREFIXES.some((p) => url.pathname.startsWith(p))) {
    event.respondWith(
      (async () => {
        const cache = await caches.open(CACHE);
        const hit = await cache.match(req);
        const refresh = fetch(req, { cache: 'no-cache' })
          .then((res) => {
            if (res.ok && res.type === 'basic') cache.put(req, res.clone());
            return res;
          })
          .catch(() => undefined);
        if (hit) {
          event.waitUntil(refresh);
          return hit;
        }
        return (await refresh) || Response.error();
      })()
    );
    return;
  }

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

// ── Web push ────────────────────────────────────────────
self.addEventListener('push', (event) => {
  let payload = {};
  try {
    payload = event.data ? event.data.json() : {};
  } catch (e) {
    return;
  }
  const n = payload.notification || {};
  const data = payload.data || {};
  const title = n.title || data.title;
  if (!title) return;
  event.waitUntil(
    (async () => {
      const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
      const inFront = windows.filter((c) => c.visibilityState === 'visible');
      if (inFront.length > 0) {
        // The app is open and in front: it shows the message itself (a toast), never a system notification on top.
        for (const c of inFront) c.postMessage({ isFirebaseMessaging: true, messageType: 'push-received', ...payload });
        return;
      }
      await self.registration.showNotification(title, {
        body: n.body || data.body || '',
        icon: new URL('icons/Icon-192.png', self.registration.scope).href,
        badge: new URL('icons/Icon-192.png', self.registration.scope).href,
        tag: n.tag || undefined,
        data: { route: data.route || '' },
      });
    })()
  );
});

// An in-app route only: '/courses/…', never another host or a path escaping the app.
function safeRoute(route) {
  return typeof route === 'string' && route.startsWith('/') && !route.startsWith('//') && !route.includes('\\') ? route : '';
}

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const route = safeRoute(event.notification.data && event.notification.data.route);
  event.waitUntil(
    (async () => {
      const scope = self.registration.scope;
      const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
      const open = windows.find((c) => c.url.startsWith(scope));
      if (open) {
        await open.focus();
        if (route) open.postMessage({ type: 'push-open', route });
        return;
      }
      await self.clients.openWindow(new URL(route ? route.slice(1) : '', scope).href);
    })()
  );
});

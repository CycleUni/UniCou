// Registers the PWA service worker (sw.js) and keeps the page up to date with it.
// A new sw.js activates at once (skipWaiting + clients.claim), but the page already running still holds the old
// app files, so it reloads once the new worker has taken over: immediately if the tab is in the background,
// otherwise the next time the user comes back to it (a reload in the middle of typing would lose their input).
(function () {
  if (!('serviceWorker' in navigator)) return;
  var hadController = !!navigator.serviceWorker.controller; // false on the very first visit: nothing to refresh
  var updated = false;

  function reloadIfIdle() {
    if (updated && document.visibilityState === 'hidden') location.reload();
  }

  navigator.serviceWorker.addEventListener('controllerchange', function () {
    if (!hadController) { hadController = true; return; } // first install claiming the page
    updated = true;
    reloadIfIdle();
  });
  // Reload when the user leaves the tab/app (never while they are using it).
  document.addEventListener('visibilitychange', reloadIfIdle);

  window.addEventListener('load', function () {
    // updateViaCache 'none': sw.js itself is never served from the HTTP cache, so a deploy is noticed.
    navigator.serviceWorker.register('sw.js', { updateViaCache: 'none' }).then(function (reg) {
      function check() { reg.update().catch(function () {}); }
      // Browsers check on navigation only; an installed PWA can stay open for days, so also check on a timer
      // and whenever the user returns to it.
      setInterval(check, 60 * 60 * 1000);
      document.addEventListener('visibilitychange', function () {
        if (document.visibilityState === 'visible') check();
      });
    }).catch(function (e) {
      console.warn('Service worker registration failed:', e);
    });
  });
})();

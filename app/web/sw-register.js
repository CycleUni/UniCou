// Registers the PWA service worker (sw.js). Skipped on hosts that cannot use one (plain http except localhost).
(function () {
  if (!('serviceWorker' in navigator)) return;
  window.addEventListener('load', function () {
    navigator.serviceWorker.register('sw.js').catch(function (e) {
      console.warn('Service worker registration failed:', e);
    });
  });
})();

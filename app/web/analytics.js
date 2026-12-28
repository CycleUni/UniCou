// Web analytics bridge (Google Analytics 4 + Microsoft Clarity, like UniBooks), driven by lib/core/analytics.
// A static file because the CSP allows no inline script. Nothing loads until init() is called with an id.
(function () {
  var gaId = '';
  var started = false;
  var paused = false;
  var clarityId = '';
  function gtag() { window.dataLayer.push(arguments); }
  function load(src) {
    var s = document.createElement('script');
    s.async = true;
    s.src = src;
    document.head.appendChild(s);
  }
  // GA adds the address bar and the referrer to every hit that names neither, events included, and those may hold a
  // secret (`/login?from=…`, a share link's `?key=`, `#token=`). Set for all hits, before the first.
  function place(path) {
    gtag('set', { page_location: location.origin + path, page_referrer: document.referrer.split(/[?#]/)[0] });
  }
  // Clarity notes the address as soon as its tag runs, so the tag waits for the first page that may be recorded.
  function loadClarity() {
    if (!clarityId) return;
    load('https://www.clarity.ms/tag/' + encodeURIComponent(clarityId));
    clarityId = '';
  }
  window.unicouAnalytics = {
    // `gateway` is the Google tag gateway path on this origin (GA_GATEWAY_PATH): the tag and its hits then stay on this
    // origin, where content blockers leave them alone. Empty = the tag comes from Google.
    init: function (ga, clarity, gateway) {
      if (started) return;
      started = true;
      if (ga) {
        gaId = ga;
        window.dataLayer = window.dataLayer || [];
        window.gtag = gtag;
        gtag('js', new Date());
        place('/');
        // Page views are sent on route changes (an SPA); no advertising signals (UniCou runs no ads).
        gtag('config', ga, { send_page_view: false, allow_google_signals: false, allow_ad_personalization_signals: false });
        load(gateway || 'https://www.googletagmanager.com/gtag/js?id=' + encodeURIComponent(ga));
      }
      if (clarity) {
        window.clarity = window.clarity || function () { (window.clarity.q = window.clarity.q || []).push(arguments); };
        clarityId = clarity;
      }
    },
    // `path` is already redacted (no query, no fragment, ids → :id); page_location is rebuilt from it so the
    // address bar's #token= never reaches GA.
    page: function (path) {
      if (!gaId) return;
      place(path);
      gtag('event', 'page_view', { page_path: path, page_location: location.origin + path, page_title: document.title });
    },
    event: function (name, params) {
      if (gaId) gtag('event', name, params || {});
      if (window.clarity) window.clarity('event', name);
    },
    // Every page with content (the allow-list is isSensitivePath in Dart): Clarity's pause (clarity-js `pause` /
    // `resume`, the maintainers' advice for sensitive pages) stops capture, and data-clarity-mask on <body> masks
    // any DOM text (Flutter's accessibility tree) in case a frame is captured anyway. Microsoft's docs do not say how
    // canvas content (CanvasKit) is treated, so we rely on pausing rather than on masking. Called before the tag
    // has loaded, the command is queued and runs first.
    sensitive: function (on) {
      on = !!on;
      if (!on) loadClarity();
      if (on === paused) return;
      paused = on;
      if (on) document.body.setAttribute('data-clarity-mask', 'true');
      else document.body.removeAttribute('data-clarity-mask');
      if (window.clarity) window.clarity(on ? 'pause' : 'resume');
    },
    // No user id reaches GA or Clarity (it would tie page views and recordings to a person). Only coarse tags.
    user: function (signedIn, role) {
      if (gaId) gtag('set', 'user_properties', { role: role || null });
      if (window.clarity) {
        window.clarity('set', 'logged_in', signedIn ? 'true' : 'false');
        if (role) window.clarity('set', 'role', role);
      }
    },
  };
})();

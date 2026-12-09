// Web analytics bridge (Google Analytics 4 + Microsoft Clarity, like UniBooks), driven by lib/core/analytics.
// A static file because the CSP allows no inline script. Nothing loads until init() is called with an id.
(function () {
  var gaId = '';
  var started = false;
  var paused = false;
  function gtag() { window.dataLayer.push(arguments); }
  function load(src) {
    var s = document.createElement('script');
    s.async = true;
    s.src = src;
    document.head.appendChild(s);
  }
  window.unicouAnalytics = {
    init: function (ga, clarity) {
      if (started) return;
      started = true;
      if (ga) {
        gaId = ga;
        window.dataLayer = window.dataLayer || [];
        window.gtag = gtag;
        gtag('js', new Date());
        // Page views are sent on route changes (an SPA); no advertising signals (UniCou runs no ads).
        gtag('config', ga, { send_page_view: false, allow_google_signals: false, allow_ad_personalization_signals: false });
        load('https://www.googletagmanager.com/gtag/js?id=' + encodeURIComponent(ga));
      }
      if (clarity) {
        window.clarity = window.clarity || function () { (window.clarity.q = window.clarity.q || []).push(arguments); };
        load('https://www.clarity.ms/tag/' + encodeURIComponent(clarity));
      }
    },
    // `path` is already redacted (no query, no fragment, ids → :id); page_location is rebuilt from it so the
    // address bar's #token= never reaches GA.
    page: function (path) {
      if (gaId) gtag('event', 'page_view', { page_path: path, page_location: location.origin + path, page_title: document.title });
    },
    event: function (name, params) {
      if (gaId) gtag('event', name, params || {});
      if (window.clarity) window.clarity('event', name);
    },
    // Exams, answers, attendance, rosters, grades and account pages: Clarity's pause (clarity-js `pause` /
    // `resume`, the maintainers' advice for sensitive pages) stops capture, and data-clarity-mask on <body> masks
    // any DOM text (Flutter's accessibility tree) in case a frame is captured anyway. Microsoft's docs do not say how
    // canvas content (CanvasKit) is treated, so we rely on pausing rather than on masking. Called before the tag
    // has loaded, the command is queued and runs first.
    sensitive: function (on) {
      on = !!on;
      if (on === paused) return;
      paused = on;
      if (on) document.body.setAttribute('data-clarity-mask', 'true');
      else document.body.removeAttribute('data-clarity-mask');
      if (window.clarity) window.clarity(on ? 'pause' : 'resume');
    },
    user: function (id, role) {
      if (gaId) {
        gtag('config', gaId, { user_id: id || null, send_page_view: false });
        gtag('set', 'user_properties', { role: role || null });
      }
      if (window.clarity) {
        // Never Clarity's identify call: a user id would tie recordings to a person. Only coarse tags.
        window.clarity('set', 'logged_in', id ? 'true' : 'false');
        if (role) window.clarity('set', 'role', role);
      }
    },
  };
})();

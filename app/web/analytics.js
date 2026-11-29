// Web analytics bridge (Google Analytics 4 + Microsoft Clarity, like UniBooks), driven by lib/core/analytics.
// A static file because the CSP allows no inline script. Nothing loads until init() is called with an id.
(function () {
  var gaId = '';
  var started = false;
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
    user: function (id, role) {
      if (gaId) {
        gtag('config', gaId, { user_id: id || null, send_page_view: false });
        gtag('set', 'user_properties', { role: role || null });
      }
      if (window.clarity) {
        if (id) window.clarity('identify', id);
        window.clarity('set', 'logged_in', id ? 'true' : 'false');
        if (role) window.clarity('set', 'role', role);
      }
    },
  };
})();

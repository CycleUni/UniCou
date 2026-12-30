// Web analytics bridge (Google Analytics 4, like UniBooks), driven by lib/core/analytics.
// A static file because the CSP allows no inline script. Nothing loads until init() is called with an id.
(function () {
  var gaId = '';
  function gtag() { window.dataLayer.push(arguments); }
  // GA adds the address bar and the referrer to every hit that names neither, events included, and those may hold a
  // secret (`/login?from=…`, a share link's `?key=`, `#token=`). Set for all hits, before the first.
  function place(path) {
    gtag('set', { page_location: location.origin + path, page_referrer: document.referrer.split(/[?#]/)[0] });
  }
  window.unicouAnalytics = {
    // The tag comes from Google and reports to Google. Never through a path of this origin (a tag gateway): the browser
    // would attach the sign-in cookie (`__Host-uc_at`) to every hit.
    init: function (ga) {
      if (gaId || !ga) return;
      gaId = ga;
      window.dataLayer = window.dataLayer || [];
      window.gtag = gtag;
      // Before 'js', which starts the tag: once started it sends a page view of its own with the full address, query
      // included, and send_page_view in 'config' comes too late to stop it.
      gtag('set', { send_page_view: false });
      place('/');
      gtag('js', new Date());
      // Page views are sent on route changes (an SPA); no advertising signals (UniCou runs no ads).
      gtag('config', ga, { send_page_view: false, allow_google_signals: false, allow_ad_personalization_signals: false });
      var s = document.createElement('script');
      s.async = true;
      s.src = 'https://www.googletagmanager.com/gtag/js?id=' + encodeURIComponent(ga);
      document.head.appendChild(s);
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
    },
    // No user id reaches GA (it would tie page views to a person). Only the role.
    user: function (signedIn, role) {
      if (gaId) gtag('set', 'user_properties', { role: role || null });
    },
  };
})();

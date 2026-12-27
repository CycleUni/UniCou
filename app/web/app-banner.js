// Safari's App Store banner on iPhone and iPad (the `apple-itunes-app` meta tag). Every address is served the same
// index.html, so the tag is added here; a static file because the CSP allows no inline script.
(function () {
  // Not on the check-in or exam pages: the student is working against the clock there and must not be led away.
  if (/^\/(exam-session|exam-ended|exam-code|courses\/[^/]+\/(exam\/[^/]+|attendance\/check-in))(\/|$)/.test(location.pathname)) return;
  var meta = document.createElement('meta');
  meta.name = 'apple-itunes-app';
  meta.content = 'app-id=6848711651';
  document.head.appendChild(meta);
})();

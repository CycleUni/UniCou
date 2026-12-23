(function () {
  var el = document.getElementById('splash');
  if (!el) return;
  // The app's saved language (shared_preferences on web: localStorage 'flutter.uc_language' = "system" | "zhTw" | "en",
  // JSON-encoded) wins over the browser language, so the splash matches the screen that follows.
  var zhUi = (function () {
    // The demo (/demo/) goes by its own address and is Chinese without one; the App's saved language is not its.
    if (/\/demo\/$/.test(new URL(document.baseURI).pathname)) return !/[?&]lang=en\b/.test(location.search);
    var pref = '';
    try {
      pref = JSON.parse(localStorage.getItem('flutter.uc_language') || '""');
    } catch (e) {}
    if (pref === 'en') return false;
    if (pref === 'zhTw') return true;
    return !/^en/i.test(navigator.language || '');
  })();
  try { document.documentElement.lang = zhUi ? 'zh-Hant-TW' : 'en'; } catch (e) {}
  // A reload keeps the tab's title: it is put back for the same address in the same tab until the App names the page.
  try {
    var was = JSON.parse(sessionStorage.getItem('uc_title') || 'null');
    var here = decodeURIComponent(location.pathname);
    if (was && was.path === here && typeof was.title === 'string' && was.title) document.title = was.title;
    else if (/^\/@[^/]+$/.test(here)) document.title = here.slice(1) + ' · UniCou';
  } catch (e) {}
  window.addEventListener('pagehide', function () {
    try {
      sessionStorage.setItem('uc_title', JSON.stringify({ path: decodeURIComponent(location.pathname), title: document.title }));
    } catch (e) {}
  });
  // Screen readers: Flutter Web draws on a canvas and builds its accessibility tree only after a hidden placeholder
  // is activated. Assistive tech usually finds it by itself; this button (first focusable element, visible only on
  // focus) lets keyboard users turn it on. Nothing is enabled for everyone else (the tree costs performance).
  var a11y = document.createElement('button');
  a11y.type = 'button';
  a11y.id = 'a11y-enable';
  a11y.textContent = zhUi ? '啟用無障礙輔助（螢幕閱讀器）' : 'Enable accessibility (screen reader)';
  a11y.addEventListener('click', function () {
    var ph = document.querySelector('flt-semantics-placeholder');
    if (ph) { ph.click(); a11y.remove(); }
    else { a11y.textContent = zhUi ? '載入完成後再按一次' : 'Press again after the app has loaded'; }
  });
  document.body.insertBefore(a11y, document.body.firstChild);
  var done = false;
  // After 0.8 s the spine starts to breathe; a fast load never shows it.
  // A thin progress bar so a slow phone connection does not look stuck. Steps come from the big files finishing
  // (the app code, the drawing engine, the font); in between it creeps forward on its own and never reaches 100%
  // until the first frame is drawn.
  var bar = document.createElement('div');
  bar.id = 'splash-bar';
  bar.setAttribute('role', 'progressbar');
  bar.setAttribute('aria-label', zhUi ? '載入中' : 'Loading');
  var fill = document.createElement('div');
  bar.appendChild(fill);
  el.appendChild(bar);
  var started = Date.now();
  function stepsDone() {
    var n = 0;
    // The WebAssembly build loads main.dart.wasm and skwasm, the JavaScript one main.dart.js and canvaskit.
    var names = [/main\.dart\.(js|wasm)/, /(canvaskit|skwasm)[^/]*\.wasm/, /NotoSansTC-Regular/];
    try {
      var entries = performance.getEntriesByType('resource');
      for (var i = 0; i < names.length; i++) {
        for (var j = 0; j < entries.length; j++) {
          if (names[i].test(entries[j].name) && entries[j].responseEnd > 0) { n++; break; }
        }
      }
    } catch (e) {}
    return n;
  }
  var shown = 0.05;
  var tick = setInterval(function () {
    var t = (Date.now() - started) / 1000;
    var creep = 0.9 * (1 - Math.exp(-t / 8));
    var target = Math.min(0.94, Math.max(creep, 0.12 + 0.26 * stepsDone()));
    if (target > shown) shown = target;
    fill.style.width = (shown * 100).toFixed(1) + '%';
  }, 200);
  fill.style.width = '5%';
  var wait = setTimeout(function () { if (!done) el.classList.add('waiting'); }, 800);
  // After 20 s: a short message and a reload button.
  var slow = setTimeout(function () {
    if (done) return;
    var zh = zhUi;
    var box = document.createElement('div');
    box.id = 'splash-slow';
    box.setAttribute('role', 'status');
    var msg = document.createElement('div');
    msg.textContent = zh ? '載入時間比預期久' : 'Taking longer than expected';
    var btn = document.createElement('button');
    btn.type = 'button';
    btn.textContent = zh ? '重新整理' : 'Reload';
    btn.addEventListener('click', function () { location.reload(); });
    box.appendChild(msg);
    box.appendChild(btn);
    el.appendChild(box);
  }, 20000);
  // Flutter web dispatches `flutter-first-frame` on window after the first frame is rendered.
  window.addEventListener('flutter-first-frame', function () {
    done = true;
    clearInterval(tick);
    clearTimeout(wait);
    clearTimeout(slow);
    // The app under it is ready: a tap goes through from now on.
    el.style.pointerEvents = 'none';
    // The bar is seen full before the splash goes: it runs to the end first, and only then the fade starts.
    var still = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    fill.style.transition = still ? 'none' : 'width 180ms ease-out';
    fill.style.width = '100%';
    setTimeout(function () {
      if (still) { el.remove(); return; }
      el.classList.add('hide');
      setTimeout(function () { el.remove(); }, 200);
    }, still ? 120 : 260);
  }, { once: true });
})();

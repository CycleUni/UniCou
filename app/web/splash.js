(function () {
  var el = document.getElementById('splash');
  if (!el) return;
  var done = false;
  // After 0.8 s the spine starts to breathe; a fast load never shows it.
  // A thin progress bar so a slow phone connection does not look stuck. Steps come from the big files finishing
  // (the app code, the CanvasKit engine, the font); in between it creeps forward on its own and never reaches 100%
  // until the first frame is drawn.
  var bar = document.createElement('div');
  bar.id = 'splash-bar';
  bar.setAttribute('role', 'progressbar');
  bar.setAttribute('aria-label', /^zh/i.test(navigator.language || '') ? '載入中' : 'Loading');
  var fill = document.createElement('div');
  bar.appendChild(fill);
  el.appendChild(bar);
  var started = Date.now();
  function stepsDone() {
    var n = 0;
    var names = ['main.dart.js', 'canvaskit', 'NotoSansTC-Regular'];
    try {
      var entries = performance.getEntriesByType('resource');
      for (var i = 0; i < names.length; i++) {
        for (var j = 0; j < entries.length; j++) {
          if (entries[j].name.indexOf(names[i]) >= 0 && entries[j].responseEnd > 0) { n++; break; }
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
    var zh = /^zh/i.test(navigator.language || '');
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
    fill.style.width = '100%';
    clearTimeout(wait);
    clearTimeout(slow);
    if (window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      el.remove();
      return;
    }
    el.classList.add('hide');
    setTimeout(function () { el.remove(); }, 200);
  }, { once: true });
})();

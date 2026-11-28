(function () {
  var el = document.getElementById('splash');
  if (!el) return;
  var done = false;
  // After 0.8 s the spine starts to breathe; a fast load never shows it.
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

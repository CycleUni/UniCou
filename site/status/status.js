// The public status page (SDD §22.50.2): reads GET /api/v1/status without credentials, once a minute.
(function () {
  var TEXT = {
    ok: '服務正常 · All systems working',
    degraded: '部分功能可能異常 · Some features may not be working',
    down: '目前連不上服務 · The service cannot be reached',
  };
  var byId = function (id) { return document.getElementById(id); };

  function show(kind, notice) {
    var state = byId('state');
    state.textContent = TEXT[kind];
    state.className = 'state ' + kind;
    byId('notice').hidden = !notice;
    if (notice) {
      byId('notice').className = 'notice ' + (notice.level === 'warning' ? 'warning' : 'info');
      byId('notice-zh').textContent = notice.message_zh;
      byId('notice-en').textContent = notice.message_en || '';
    }
    byId('checked').textContent = '最後檢查 · Last checked: ' + new Date().toLocaleString();
  }

  function check() {
    fetch('/api/v1/status', { credentials: 'omit', cache: 'no-store' })
      .then(function (r) {
        if (!r.ok) throw new Error(String(r.status));
        return r.json();
      })
      .then(function (s) { show(s.status === 'ok' ? 'ok' : 'degraded', s.notice); })
      .catch(function () { show('down', null); });
  }

  check();
  setInterval(function () {
    if (!document.hidden) check();
  }, 60000);
})();

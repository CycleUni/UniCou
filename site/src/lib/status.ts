// The public status page (SDD §22.50.2): reads GET /api/v1/status without credentials, once a minute.

interface Notice {
  level: 'info' | 'warning';
  message_zh: string;
  message_en: string | null;
}

interface Status {
  status: 'ok' | 'degraded';
  notice: Notice | null;
}

const TEXT = {
  ok: '服務正常 · All systems working',
  degraded: '部分功能可能異常 · Some features may not be working',
  down: '目前無法連線至服務 · The service cannot be reached',
};

function byId(id: string): HTMLElement {
  const el = document.getElementById(id);
  if (!el) throw new Error(`#${id} is not on the page`);
  return el;
}

function show(kind: keyof typeof TEXT, notice: Notice | null): void {
  const state = byId('state');
  state.textContent = TEXT[kind];
  state.className = `state ${kind}`;
  byId('notice').hidden = !notice;
  if (notice) {
    byId('notice').className = `notice ${notice.level === 'warning' ? 'warning' : 'info'}`;
    byId('notice-zh').textContent = notice.message_zh;
    byId('notice-en').textContent = notice.message_en || '';
  }
  byId('checked').textContent = `最後檢查 · Last checked: ${new Date().toLocaleString()}`;
}

async function check(): Promise<void> {
  try {
    const response = await fetch('/api/v1/status', { credentials: 'omit', cache: 'no-store' });
    if (!response.ok) throw new Error(String(response.status));
    const { status, notice } = (await response.json()) as Status;
    show(status === 'ok' ? 'ok' : 'degraded', notice);
  } catch {
    show('down', null);
  }
}

export function startStatusPage(): void {
  void check();
  setInterval(() => {
    if (!document.hidden) void check();
  }, 60_000);
}

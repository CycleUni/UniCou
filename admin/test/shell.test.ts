import { beforeEach, describe, expect, it, vi } from 'vitest';

const cachedGet = vi.fn();
vi.mock('../src/lib/api', async (orig) => ({ ...(await orig<typeof import('../src/lib/api')>()), cachedGet }));

const { ApiError } = await import('../src/lib/api');
const { bootstrap, showCounts } = await import('../src/lib/shell');

beforeEach(() => {
  document.body.innerHTML = '<main><h1>T</h1></main>';
  delete document.body.dataset.state;
  cachedGet.mockReset();
});

describe('bootstrap(): the first request of a page', () => {
  it.each([
    [0, 'common.errUnavailable'],
    [503, 'common.errUnavailable'],
    [403, 'common.errForbidden'],
    [429, 'common.errThrottled'],
  ])('shows an error state instead of a blank page for ApiError %i', async (status, code) => {
    cachedGet.mockRejectedValueOnce(new ApiError(status, code));
    await expect(bootstrap()).rejects.toBeInstanceOf(ApiError);
    expect(document.body.dataset.state).toBe('offline');
    expect(document.querySelector('.offline')).not.toBeNull();
  });

  it('leaves the page alone for an error that is not an ApiError', async () => {
    cachedGet.mockRejectedValueOnce(new Error('bug'));
    await expect(bootstrap()).rejects.toThrow('bug');
    expect(document.querySelector('.offline')).toBeNull();
  });
});

describe('bootstrap(): the counts in the menu', () => {
  const menu = async (admin_scope: string, open_reports: number | null) => {
    document.body.innerHTML = '<nav><a href="/reports/" data-platform-only hidden>R<span data-count="open-reports" hidden></span></a></nav><main></main>';
    cachedGet.mockImplementation(async (path: string) =>
      path === '/me' ? { id: 'a', role: 'admin', admin_scope, display_name: 'A', school: { id: 's', name: 'S' } } : { pending_teachers: 0, open_reports },
    );
    await bootstrap();
    await Promise.resolve();
    return { link: document.querySelector('a')!, count: document.querySelector('span')! };
  };

  it('open reports come with the overview: one request for both counts', async () => {
    const { link, count } = await menu('platform', 120);
    expect(link.hidden).toBe(false);
    expect(count.hidden).toBe(false);
    expect(count.textContent).toBe('99+');
    expect(cachedGet.mock.calls.map(([p]) => p)).toEqual(['/me', '/admin/overview']);
  });

  it('the dashboard reads the overview itself: not asked twice, and its counts reach the menu', async () => {
    document.body.innerHTML = '<nav><span data-count="open-reports" hidden></span></nav><main></main>';
    cachedGet.mockResolvedValue({ id: 'a', role: 'admin', admin_scope: 'platform', display_name: 'A' });
    await bootstrap({ counts: false });
    expect(cachedGet.mock.calls.map(([p]) => p)).toEqual(['/me']);
    showCounts({ pending_teachers: 0, open_reports: 3 } as Parameters<typeof showCounts>[0]);
    expect(document.querySelector('span')!.textContent).toBe('3');
  });

  it('a school admin sees neither the page nor a count', async () => {
    const { link, count } = await menu('school', null);
    expect(link.hidden).toBe(true);
    expect(count.hidden).toBe(true);
  });
});

describe('bootstrap(): the folded menu of a narrow window', () => {
  it('opens and closes from its button, and Escape closes it and returns the focus', async () => {
    document.body.innerHTML = '<button id="menu-toggle" aria-expanded="false" aria-controls="menu"></button><nav id="menu"></nav><main></main>';
    cachedGet.mockResolvedValue({ id: 'a', role: 'admin', admin_scope: 'platform', display_name: 'A', school: null });
    await bootstrap({ counts: false });
    const button = document.getElementById('menu-toggle') as HTMLButtonElement;
    button.click();
    expect(button.getAttribute('aria-expanded')).toBe('true');
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }));
    expect(button.getAttribute('aria-expanded')).toBe('false');
    expect(document.activeElement).toBe(button);
    button.click();
    button.click();
    expect(button.getAttribute('aria-expanded')).toBe('false');
  });
});

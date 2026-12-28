// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { startStatusPage } from '../src/lib/status';

const fetchMock = vi.fn<typeof fetch>();
const answer = (body: unknown, status = 200) => fetchMock.mockResolvedValueOnce(new Response(JSON.stringify(body), { status }));
const el = (id: string) => document.getElementById(id)!;
/** Lets the check that is under way finish. */
const settle = () => vi.advanceTimersByTimeAsync(0);
const nextMinute = () => vi.advanceTimersByTimeAsync(60_000);

beforeEach(() => {
  vi.useFakeTimers();
  fetchMock.mockReset();
  vi.stubGlobal('fetch', fetchMock);
  document.body.innerHTML =
    '<p id="state"></p><section id="notice" hidden><p id="notice-zh"></p><p id="notice-en"></p></section><p id="checked"></p>';
});
afterEach(() => vi.useRealTimers());

describe('the status page', () => {
  it('asks at once, without credentials or a cached answer', async () => {
    answer({ status: 'ok', notice: null });
    startStatusPage();
    await settle();
    expect(fetchMock).toHaveBeenCalledExactlyOnceWith('/api/v1/status', { credentials: 'omit', cache: 'no-store' });
    expect(el('state').textContent).toContain('服務正常');
    expect(el('state').className).toBe('state ok');
    expect(el('notice').hidden).toBe(true);
    expect(el('checked').textContent).toContain('最後檢查');
  });

  it('says when some features may not be working', async () => {
    answer({ status: 'degraded', notice: null });
    startStatusPage();
    await settle();
    expect(el('state').className).toBe('state degraded');
  });

  it.each([
    ['an error answer', () => answer({}, 500)],
    ['no answer', () => fetchMock.mockRejectedValueOnce(new TypeError('network'))],
    ['something that is not JSON', () => fetchMock.mockResolvedValueOnce(new Response('<html>'))],
  ])('says the service cannot be reached: %s', async (_, arrange) => {
    arrange();
    startStatusPage();
    await settle();
    expect(el('state').textContent).toContain('目前無法連線至服務');
    expect(el('state').className).toBe('state down');
  });

  it('shows a notice as plain text, and hides it once it is gone', async () => {
    answer({ status: 'ok', notice: { level: 'warning', message_zh: '今晚 <b>維護</b>', message_en: null } });
    startStatusPage();
    await settle();
    expect(el('notice').hidden).toBe(false);
    expect(el('notice').className).toBe('notice warning');
    expect(el('notice-zh').textContent).toBe('今晚 <b>維護</b>');
    expect(el('notice-zh').children).toHaveLength(0);
    expect(el('notice-en').textContent).toBe('');

    answer({ status: 'ok', notice: null });
    await nextMinute();
    expect(el('notice').hidden).toBe(true);
  });

  it('does not ask while nobody is looking', async () => {
    answer({ status: 'ok', notice: null });
    startStatusPage();
    await settle();
    const hidden = vi.spyOn(document, 'hidden', 'get').mockReturnValue(true);
    await nextMinute();
    expect(fetchMock).toHaveBeenCalledTimes(1);
    hidden.mockReturnValue(false);
    answer({ status: 'ok', notice: null });
    await nextMinute();
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });
});

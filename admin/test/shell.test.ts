import { beforeEach, describe, expect, it, vi } from 'vitest';

const cachedGet = vi.fn();
vi.mock('../src/lib/api', async (orig) => ({ ...(await orig<typeof import('../src/lib/api')>()), cachedGet }));

const { ApiError } = await import('../src/lib/api');
const { bootstrap } = await import('../src/lib/shell');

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

// app/web/app-banner.js is tested here because the App has no JavaScript test runner.
import { describe, expect, it } from 'vitest';
import wrangler from '../../api/wrangler.jsonc?raw';
import source from '../../app/web/app-banner.js?raw';
import page from '../../app/web/index.html?raw';

function banners(pathname: string): string[] {
  const doc = document.implementation.createHTMLDocument();
  new Function('location', 'document', source)({ pathname }, doc);
  return Array.from(doc.head.querySelectorAll('meta[name="apple-itunes-app"]'), (m) => m.getAttribute('content') ?? '');
}

const appId = /"APP_STORE_URL":\s*"[^"]*\/id(\d+)"/.exec(wrangler)?.[1];

describe('app-banner.js', () => {
  it('the banner names the App of APP_STORE_URL', () => {
    expect(appId).toBeDefined();
    for (const path of ['/', '/courses/join', '/shared-questions']) expect(banners(path), path).toEqual([`app-id=${appId}`]);
  });

  it('no banner on check-in or exam pages', () => {
    for (const path of ['/courses/c1/attendance/check-in', '/courses/c1/exam/a1', '/exam-session', '/exam-ended', '/exam-code']) {
      expect(banners(path), path).toEqual([]);
    }
  });

  it('the page runs it while it loads: not async or deferred, or Safari may have looked already', () => {
    expect(page).toContain('<script src="app-banner.js"></script>');
  });

  it('only whole path segments leave the banner out', () => {
    for (const path of ['/examples', '/exam-codes', '/courses/c1/exams', '/courses/c1/attendance/check-ins']) {
      expect(banners(path), path).toHaveLength(1);
    }
  });
});

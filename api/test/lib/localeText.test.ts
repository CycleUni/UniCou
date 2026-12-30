import { describe, expect, it } from 'vitest';
import { guestLocale } from '../../src/lib/localeText';

describe('guestLocale', () => {
  it('is Chinese when the browser lists Chinese anywhere, English when it asks for English first, else Chinese', () => {
    expect(guestLocale('en-US,en;q=0.9,zh-TW;q=0.8,zh;q=0.7')).toBe('zh-TW');
    expect(guestLocale('zh-TW,zh;q=0.9,en;q=0.8')).toBe('zh-TW');
    expect(guestLocale('en-US,en;q=0.9')).toBe('en');
    expect(guestLocale('EN')).toBe('en');
    expect(guestLocale('fr-FR,en;q=0.9')).toBe('zh-TW');
    expect(guestLocale(undefined)).toBe('zh-TW');
  });
});

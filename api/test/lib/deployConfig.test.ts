/** `npm run deploy:check` (SDD §22.46): a real deploy stops when a setting it cannot work without is missing. */
import { describe, expect, it } from 'vitest';
import { deployProblems } from '../../scripts/deploy-config.mjs';

const good = {
  SITE_ORIGIN: 'https://unicou.example.workers.dev',
  TURNSTILE_SITE_KEY: '0x4AAAAAAA',
  PRIVACY_URL: 'https://cycleuni.example/about/privacy',
  TERMS_URL: 'https://cycleuni.example/about/terms',
  ABOUT_BASE: 'https://cycleuni.example/about',
};

describe('deployProblems', () => {
  it('passes a complete configuration', () => {
    expect(deployProblems({ vars: good })).toEqual([]);
  });

  it.each(Object.keys(good))('stops without %s and names it', (key) => {
    for (const value of ['', '  ', `TODO_${key}`, undefined]) {
      const problems = deployProblems({ vars: { ...good, [key]: value } });
      expect(problems).toHaveLength(1);
      expect(problems[0]).toContain(`vars.${key} is missing`);
    }
  });

  it('refuses URLs that only work on the developer’s machine', () => {
    for (const value of ['http://localhost:5173/about', 'https://127.0.0.1/privacy', 'http://cycleuni.example/privacy', 'privacy']) {
      expect(deployProblems({ vars: { ...good, PRIVACY_URL: value } })).toEqual(['vars.PRIVACY_URL must be a public https URL']);
    }
  });

  it('refuses EXPOSE_STACK (stack traces in 500 responses) in any deployed scope', () => {
    expect(deployProblems({ vars: { ...good, EXPOSE_STACK: '1' }, env: { staging: { vars: { EXPOSE_STACK: '1' } } } })).toEqual([
      'vars.EXPOSE_STACK must not be set in a deployed config (stack traces in 500 responses)',
      'env.staging.vars.EXPOSE_STACK must not be set in a deployed config (stack traces in 500 responses)',
    ]);
  });

  it('still stops on any other placeholder, per-env ones too', () => {
    expect(deployProblems({ vars: { ...good, FCM_PROJECT_ID: 'TODO_FCM' }, env: { staging: { vars: { X: 'TODO_X' } } } })).toEqual([
      'vars.FCM_PROJECT_ID is still the placeholder TODO_FCM',
      'env.staging.vars.X is still the placeholder TODO_X',
    ]);
  });
});

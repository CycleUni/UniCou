/**
 * What is done when an isolate starts instead of in its first request. Start-up is not part of any request's CPU time (Workers
 * limits), and most isolates serve few requests, so work every request needs belongs there.
 */
/// <reference types="vite/client" />
import { describe, expect, it } from 'vitest';
import { app } from '../src/app';

const sources = import.meta.glob<string>(['../src/**/*.ts', '../../mcp-server/src/**/*.ts'], {
  query: '?raw',
  import: 'default',
  eager: true,
});

describe('start-up', () => {
  it('has filed the routes before the first request', () => {
    // "SmartRouter + TrieRouter" once built, "SmartRouter" before.
    expect(app.router.name).toMatch(/^SmartRouter \+ /);
  });

  it('loads nothing inside a request that requests commonly need', () => {
    const lazy = Object.entries(sources).flatMap(([file, source]) =>
      [...source.matchAll(/\bimport\('([^']+)'\)(?![.<])/g)].map((m) => `${file.replace(/^.*?(src|mcp-server)\//, '$1/')}: ${m[1] ?? ''}`),
    );
    expect(lazy.sort()).toEqual([
      // Statically loaded by the MCP gateway already; this only breaks an import cycle.
      'src/routes/aiChanges.ts: ../mcp/changes',
      // Slow to start and rarely used.
      'src/services/accounts/passkeys.ts: @simplewebauthn/server',
      'src/services/accounts/passkeys.ts: @simplewebauthn/server/helpers',
    ]);
  });
});

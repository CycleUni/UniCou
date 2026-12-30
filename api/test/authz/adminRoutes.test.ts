/** Every /admin route says what it needs (middleware/adminAccess.ts): one that declares nothing would be open to any administrator. */
import { findTargetHandler } from 'hono/utils/handler';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';

const declared = new Map<string, unknown[]>();
for (const r of app.routes) {
  if (r.method === 'ALL' || !r.path.startsWith('/api/v1/admin/')) continue;
  const need = (findTargetHandler(r.handler) as { adminNeed?: unknown }).adminNeed;
  const key = `${r.method} ${r.path}`;
  declared.set(key, [...(declared.get(key) ?? []), ...(need === undefined ? [] : [need])]);
}

describe('admin routes declare their permission', () => {
  it('found the routes', () => {
    expect(declared.size).toBeGreaterThan(40);
  });

  it.each([...declared.entries()])('%s declares exactly one', (_route, needs) => {
    expect(needs).toHaveLength(1);
  });
});

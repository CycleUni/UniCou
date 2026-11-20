/**
 * zod coverage (SDD §7 #36): every route validates its inputs.
 *  - routes with path params run validate('param', …);
 *  - writes (POST/PUT/PATCH/DELETE) run validate('json', …) or noBody().
 */
import { describe, expect, it } from 'vitest';
import { app } from '../src/app';
import { validatesTarget } from '../src/middleware/validate';

const WRITES = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);

describe('zod coverage', () => {
  const routes = new Map<string, Set<string>>();
  for (const r of app.routes) {
    if (r.method === 'ALL' || !r.path.startsWith('/api/v1')) continue;
    const key = `${r.method} ${r.path}`;
    const tags = routes.get(key) ?? new Set<string>();
    const t = validatesTarget(r.handler);
    if (t !== undefined) tags.add(t);
    routes.set(key, tags);
  }

  it('found the API routes', () => {
    expect(routes.size).toBeGreaterThan(20);
  });

  it.each([...routes.entries()])('%s', (key, tags) => {
    const [method = '', path = ''] = key.split(' ');
    if (path.includes('/:')) expect(tags.has('param'), `${key} must validate path params`).toBe(true);
    if (WRITES.has(method)) expect(tags.has('json') || tags.has('none'), `${key} must validate its body or declare noBody()`).toBe(true);
  });
});

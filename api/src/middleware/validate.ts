/**
 * zod validation for every input target (SDD §7 #16, #36). Issue messages are i18n keys;
 * failures become 400 common.errValidation with `fields: { "<path>": "<i18nKey>" }`.
 * JSON bodies are read through readCapped so oversized bodies are rejected while streaming.
 */
import type { Context, Env as HonoEnv, MiddlewareHandler, ValidationTargets } from 'hono';
import type { z } from 'zod';
import { readCappedText } from '../lib/body';
import { AppError } from '../lib/errors';
import { BODY_LIMITS, type BodyLimitKind } from '../lib/limits';

type Target = 'json' | 'query' | 'param' | 'header';

export function issuesToFields(issues: readonly z.core.$ZodIssue[]): Record<string, string> {
  const fields: Record<string, string> = {};
  for (const issue of issues) {
    const key = issue.path.length === 0 ? '_' : issue.path.map(String).join('.');
    // Schemas set i18n keys as messages; zod's built-in English messages fall back to a code-based key.
    const message = /^[a-z][\w]*(\.[\w]+)+$/i.test(issue.message) ? issue.message : `common.validation.${issue.code}`;
    fields[key] ??= message;
  }
  return fields;
}

export function validationError(fields: Record<string, string>): AppError {
  return new AppError('common.errValidation', { extra: { fields } });
}

/** Marks a handler chain as validated, for test/zod-coverage.test.ts. */
export const VALIDATES = Symbol.for('unicou.validates');
type Tagged = MiddlewareHandler & { [VALIDATES]?: Target | 'none' };

async function readInput(c: Context, target: Target, limit: BodyLimitKind, optional: boolean): Promise<unknown> {
  switch (target) {
    case 'json': {
      const ct = c.req.header('content-type') ?? '';
      if (optional && ct === '' && (c.req.header('content-length') ?? '0') === '0') return {};
      if (!/^application\/json\b/i.test(ct)) throw new AppError('common.errUnsupportedMediaType');
      const text = await readCappedText(c.req.raw, BODY_LIMITS[limit]);
      // HTTP clients (dio, fetch wrappers) often send `Content-Type: application/json` with no body; for an
      // optional body that means "nothing", not malformed JSON (cookie refresh and logout rely on this).
      if (optional && text.trim() === '') return {};
      try {
        return JSON.parse(text) as unknown;
      } catch {
        throw validationError({ _: 'common.validation.invalidJson' });
      }
    }
    case 'query':
      return c.req.query();
    case 'param':
      return c.req.param();
    case 'header':
      return c.req.header();
  }
}

/** Usage: `route.post('/x', validate('json', schema), (c) => c.req.valid('json'))`. */
export function validate<T extends z.ZodType, K extends Target, E extends HonoEnv = HonoEnv, P extends string = string>(
  target: K,
  schema: T,
  opts: { limit?: BodyLimitKind; optional?: boolean } = {},
): MiddlewareHandler<E, P, { in: { [k in K]: z.input<T> }; out: { [k in K]: z.output<T> } } & Partial<ValidationTargets>> {
  const mw: MiddlewareHandler<E, P> = async (c, next) => {
    const input = await readInput(c, target, opts.limit ?? 'json', opts.optional ?? false);
    const result = await schema.safeParseAsync(input);
    if (!result.success) {
      // SDD §9.1: malformed path ids are indistinguishable from missing resources.
      if (target === 'param') throw new AppError('common.errNotFound');
      throw validationError(issuesToFields(result.error.issues));
    }
    c.req.addValidatedData(target, result.data as Record<string, unknown>);
    await next();
  };
  (mw as Tagged)[VALIDATES] = target;
  return mw;
}

/**
 * For writes that take no input: rejects a non-empty body (so clients cannot believe extra fields were
 * honoured) and marks the route as deliberately bodyless for the zod-coverage test.
 */
export function noBody(): MiddlewareHandler {
  const mw: MiddlewareHandler = async (c, next) => {
    const len = c.req.header('content-length');
    if (len !== undefined && len !== '0') {
      const text = (await readCappedText(c.req.raw, BODY_LIMITS.json)).trim();
      if (text !== '' && text !== '{}') throw validationError({ _: 'common.validation.unexpectedBody' });
    }
    await next();
  };
  (mw as Tagged)[VALIDATES] = 'none';
  return mw;
}

export function validatesTarget(handler: unknown): Target | 'none' | undefined {
  return typeof handler === 'function' ? (handler as Tagged)[VALIDATES] : undefined;
}

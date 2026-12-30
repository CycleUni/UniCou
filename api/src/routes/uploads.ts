/** /api/v1/uploads*, /api/v1/files/{fid} (SDD §9.2, files, §13). */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { getAuth, presentedAccessToken, requireAuth, signedInWith } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { verifyJwt } from '../lib/jwt';
import { noBody, validate } from '../middleware/validate';
import { uuid } from '../schemas/common';
import { createDownloadUrl, createUpload, downloadRead, PURPOSE_NAMES, putUpload, serveFile } from '../services/files/uploads';
import { requestMeta } from './helpers';

const createBody = z
  .object({
    purpose: z.enum(PURPOSE_NAMES),
    course_id: uuid.optional(),
    content_type: z
      .string()
      .regex(/^[\w.+-]+\/[\w.+-]+$/, 'upload.validation.contentType')
      .max(100),
    size: z.number().int().min(1),
    name: z.string().trim().min(1).max(200).optional(),
  })
  .superRefine((b, ctx) => {
    if (b.purpose === 'set_media') {
      if (b.course_id !== undefined) ctx.addIssue({ code: 'custom', path: ['course_id'], message: 'common.validation.invalidValue' });
    } else if (b.course_id === undefined) {
      ctx.addIssue({ code: 'custom', path: ['course_id'], message: 'common.validation.invalidId' });
    }
  });
const fidParam = z.object({ fid: uuid });
/** The PUT body is raw bytes (checked while streaming); this marks the route as validated for zod-coverage. */
const rawBody = Object.assign(async (_c: unknown, next: () => Promise<void>) => next(), { [Symbol.for('unicou.validates')]: 'json' });

const signedInFile = signedInWith((db, userId, c) => downloadRead(db, c.req.param('fid') ?? '', userId));

export const uploadRoutes = new Hono<AppEnv>()
  .post('/', requireAuth(), platformRateLimit('upload', '30/min'), validate('json', createBody), async (c) =>
    c.json(await createUpload(c.env, getAuth(c).userId, c.req.valid('json'), getAuth(c).exam), 201),
  )
  // Authenticated by the upload token (`Authorization: Upload <jwt>`), not by a session.
  .put('/:fid', validate('param', fidParam), platformRateLimit('upload', '30/min'), rawBody, async (c) =>
    c.json(await putUpload(c.env, c.req.valid('param').fid, c.req.raw, requestMeta(c)), 201),
  )
  .post(
    '/:fid/download-url',
    signedInFile.guard,
    validate('param', fidParam),
    platformRateLimit('download-url', '120/min'),
    noBody(),
    async (c) =>
      c.json(
        await createDownloadUrl(
          c.env,
          getAuth(c).userId,
          c.req.valid('param').fid,
          signedInFile.of(c),
          { url: c.req.url, header: (n) => c.req.header(n) },
          getAuth(c).exam,
        ),
      ),
  );

export const fileRoutes = new Hono<AppEnv>().get(
  '/:fid',
  validate('param', fidParam),
  validate('query', z.object({ t: z.string().min(1).max(4096) })),
  async (c) =>
    serveFile(
      c.env,
      c.req.valid('param').fid,
      c.req.valid('query').t,
      await presentedViewer(c.env.SECRET_KEY, presentedAccessToken(c)),
      (p) => {
        c.executionCtx.waitUntil(p);
      },
    ),
);

/**
 * Subject of a validly signed access token on the request, if any. `<img>` / native image loaders cannot always send
 * credentials, so the signed URL still works without them; but when they are sent, serveFile requires the URL to have been
 * issued to that same user. Unreadable or expired tokens are ignored (the URL is a bearer link either way).
 */
export async function presentedViewer(secret: string | undefined, token: string | null): Promise<string | undefined> {
  if (token === null) return undefined;
  try {
    return (await verifyJwt(secret, 'access', token)).sub;
  } catch {
    return undefined;
  }
}

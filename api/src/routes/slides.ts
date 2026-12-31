/**
 * Slides with live questions (SDD §22.51.3): /api/v1/courses/{cid}/slides* (course staff) and the signed page
 * images (a student gets the URL of one page from GET /activities/{aid}/slide, routes/activities.ts). The whole module answers 404 unless the SLIDES_ENABLED var is "1".
 */
import { Hono, type MiddlewareHandler } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { getAuth, presentedAccessToken, requireAuth } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { optionalIdempotencyKey, REPLAYED_HEADER } from '../middleware/idempotency';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { askOnPage, createDeck, deleteDeck, getDeck, listDecks, putPage, servePage, slidesEnabled } from '../services/slides/slides';
import { requestMeta } from './helpers';
import { presentedViewer } from './uploads';

export const slidesOn: MiddlewareHandler<AppEnv> = async (c, next) => {
  if (!slidesEnabled(c.env)) throw new AppError('common.errNotFound');
  await next();
};

const pageNo = z.coerce.number().int().min(1).max(POLICY.SLIDES_PAGES_MAX);
const deckParam = z.object({ cid: uuid, deckId: uuid });
const pageParam = deckParam.extend({ page: pageNo });

const deckBody = z.strictObject({
  title: z.string().trim().min(1, 'slides.validation.titleRequired').max(200, 'slides.validation.titleTooLong'),
  /** The teacher states they may use this material in class. */
  rights_confirmed: z.literal(true, 'slides.validation.rightsRequired'),
  pages: z
    .array(
      z.strictObject({
        content_type: z.enum(['image/webp', 'image/jpeg'], 'slides.validation.pageType'),
        size: z.number().int().min(1).max(POLICY.SLIDES_PAGE_MAX_BYTES, 'slides.validation.pageTooLarge'),
      }),
    )
    .min(1, 'slides.validation.noPages')
    .max(POLICY.SLIDES_PAGES_MAX, 'slides.validation.tooManyPages'),
});

const askBody = z.strictObject({ type: z.enum(['single', 'multi', 'text'], 'activities.validation.itemType') });

/** The PUT body is raw bytes (checked in putPage); this marks the route as validated for zod-coverage. */
const rawBody = Object.assign(async (_c: unknown, next: () => Promise<void>) => next(), { [Symbol.for('unicou.validates')]: 'json' });

export const courseSlideRoutes = new Hono<AppEnv>()
  .get('/:cid/slides', requireAuth(), slidesOn, validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listDecks(c.env, getCourse(c).courseId));
  })
  .post(
    '/:cid/slides',
    requireAuth(),
    slidesOn,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('slides', '30/min'),
    validate('json', deckBody),
    async (c) => c.json(await createDeck(c.env, getCourse(c).courseId, c.req.valid('json')), 201),
  )
  .put(
    '/:cid/slides/:deckId/pages/:page',
    requireAuth(),
    slidesOn,
    validate('param', pageParam),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('slides-page', '120/min'),
    rawBody,
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await putPage(c.env, getCourse(c).courseId, p.deckId, p.page, c.req.raw), 201);
    },
  )
  .get('/:cid/slides/:deckId', requireAuth(), slidesOn, validate('param', deckParam), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getDeck(c.env, getCourse(c).courseId, c.req.valid('param').deckId, getAuth(c).userId));
  })
  .delete(
    '/:cid/slides/:deckId',
    requireAuth(),
    slidesOn,
    validate('param', deckParam),
    requireCourseRole(STAFF),
    platformRateLimit('slides', '30/min'),
    noBody(),
    async (c) => {
      await deleteDeck(c.env, getCourse(c).courseId, c.req.valid('param').deckId);
      return c.body(null, 204);
    },
  )
  .post(
    '/:cid/slides/:deckId/pages/:page/questions',
    requireAuth(),
    slidesOn,
    validate('param', pageParam),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-quick', '30/min'),
    optionalIdempotencyKey(),
    validate('json', askBody),
    async (c) => {
      const p = c.req.valid('param');
      const { activity, replayed } = await askOnPage(
        c.env,
        getCourse(c).courseId,
        p.deckId,
        p.page,
        getAuth(c).userId,
        c.req.valid('json').type,
        c.get('idemKey'),
        requestMeta(c),
      );
      if (replayed) c.header(REPLAYED_HEADER, 'true');
      return c.json(activity, replayed ? 200 : 201);
    },
  );

/** Authenticated by the signed URL (image loaders send no credentials), like /files. */
export const slideFileRoutes = new Hono<AppEnv>().get(
  '/pages/:deckId/:page',
  slidesOn,
  validate('param', z.object({ deckId: uuid, page: pageNo })),
  validate('query', z.object({ t: z.string().min(1).max(4096) })),
  async (c) => {
    const p = c.req.valid('param');
    const viewer = await presentedViewer(c.env.SECRET_KEY, presentedAccessToken(c));
    return servePage(c.env, p.deckId, p.page, c.req.valid('query').t, viewer, (job) => {
      c.executionCtx.waitUntil(job);
    });
  },
);

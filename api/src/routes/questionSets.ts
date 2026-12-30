/**
 * /api/v1/me/question-sets (SDD §22.72, §22.95): the caller's own question sets; somebody else's is 404.
 *  - GET    /                      metadata of every set
 *  - GET    /template              the import template (the course import's, without needing a course)
 *  - POST   /preview               check a file; writes nothing
 *  - POST   /                      create from a file, or from JSON {title, items}
 *  - GET/PATCH/DELETE /{iid}       one set with its answers and results / edit (rev) / delete
 *  - PUT    /{iid}                 the whole set as given, under this id: taking back an AI tool's change or deletion (docs/11 §8)
 *  - POST   /{iid}/items           append 1–200 items atomically without sending the whole set (idempotent)
 *  - DELETE /{iid}/items           remove exact items by id (the undo of append)
 *  - PUT    /{iid}/progress        the results and the finished rounds, once per practice session
 *  - GET     /{iid}/share          title and whether it is shared, never the link
 *  - POST/DELETE /{iid}/share      the share link: on (`renew`: a new one) / off (SDD §22.82)
 *  - POST   /{iid}/add-to-course   staff of an active course: copy questions (and pictures) into its bank
 *
 * /api/v1/shared-question-sets (SDD §22.82, §22.95): somebody's set behind its share link. The token is in the body, never in the address.
 *  - POST   /open                  the questions without the answers; the owner is told it is their own
 *  - POST   /picture               download URL for a picture referenced by the shared set
 *  - POST   /save                  a copy among the caller's own sets (with its own copies of any pictures)
 */
import { Hono, type MiddlewareHandler } from 'hono';
import type { z } from 'zod';
import type { AppEnv } from '../env';
import { sha256Hex } from '../lib/crypto';
import { AppError } from '../lib/errors';
import { BODY_LIMITS } from '../lib/limits';
import { isInternalRecord } from '../mcp/internal';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { idempotentCreate } from '../middleware/idempotentCreate';
import { platformRateLimit } from '../middleware/rateLimit';
import { issuesToFields, noBody, validate, VALIDATES, validationError } from '../middleware/validate';
import { questionTemplateQuery } from '../schemas/activities';
import { params } from '../schemas/common';
import {
  addToCourseBody,
  questionSetAppendItemsBody,
  questionSetCreateBody,
  questionSetCsvBody,
  questionSetDeleteItemsBody,
  questionSetImportQuery,
  questionSetPatchBody,
  questionSetProgressBody,
  questionSetPutBody,
  questionSetShareBody,
  sharedSetBody,
  sharedSetPictureBody,
  type SetItemInput,
} from '../schemas/questionSets';
import {
  addSetToCourse,
  appendQuestionSetItems,
  createQuestionSet,
  createQuestionSetFromFile,
  deleteQuestionSet,
  deleteQuestionSetItems,
  previewSetFile,
  putQuestionSet,
  questionSetRead,
  questionSetsRead,
  saveProgress,
  updateQuestionSet,
} from '../services/questionSets/questionSets';
import { pictureUrls } from '../services/questionSets/pictures';
import { openSharedSet, saveSharedSet, sharedSetPicture, shareQuestionSet, unshareQuestionSet } from '../services/questionSets/sharing';
import { recordView } from '../services/questionSets/views';
import { requestMeta } from './helpers';
import { rawFile, readQuestionFile, readUpload, sendTemplate, type QuestionFile } from './questionFile';

/** Sheets stay 1 MB; QTI packages carry pictures, so they share the course import's cap (SDD §22.95). */
const MAX = { sheet: BODY_LIMITS.questionImport, qti: BODY_LIMITS.qtiImport };

type CreateInput = { title: string; items: SetItemInput[] } | { title: string; file: QuestionFile; skipInvalid: boolean };
type SetsEnv = AppEnv & { Variables: { setInput?: CreateInput } };

function parsed<T extends z.ZodType>(schema: T, value: unknown): z.output<T> {
  const r = schema.safeParse(value);
  if (!r.success) throw validationError(issuesToFields(r.error.issues));
  return r.data;
}

const hasCsv = (v: unknown): boolean => typeof v === 'object' && v !== null && 'csv' in v;

/**
 * The create body: a raw file (its title in the query), JSON {title, csv} or JSON {title, items}. What idempotentCreate
 * compares is the digest of the bytes, so the same key with another file is refused.
 */
const createInput: MiddlewareHandler<SetsEnv> = async (c, next) => {
  const query = parsed(questionSetImportQuery, c.req.query());
  const skipInvalid = query.skip_invalid === '1';
  const { bytes, json } = await readUpload(c, MAX);
  let input: CreateInput;
  if (json === null) {
    const file = rawFile(c, bytes);
    if (query.title === undefined) throw validationError({ title: 'qset.validation.title' });
    input = { title: query.title, file, skipInvalid };
  } else if (hasCsv(json.value)) {
    const body = parsed(questionSetCsvBody, json.value);
    input = { title: body.title, file: { bytes: new TextEncoder().encode(body.csv), format: 'sheet' }, skipInvalid };
  } else input = parsed(questionSetCreateBody, json.value);
  c.set('setInput', input);
  c.req.addValidatedData('json', { title: input.title, skipInvalid, sha256: await sha256Hex(bytes) });
  await next();
};
/** The body is read and checked in the route itself (for test/zod-coverage.test.ts). */
const checksBody = <T extends MiddlewareHandler<SetsEnv>>(mw: T): T => Object.assign(mw, { [VALIDATES]: 'json' });

const signedInSets = signedInWith(questionSetsRead);
// A bad id reads nothing here and is refused by `validate` right after.
const signedInSet = signedInWith((db, userId, c) => {
  const id = params.iid.safeParse(c.req.param()).data;
  return id && questionSetRead(db, userId, id.iid);
});

export const questionSetRoutes = new Hono<SetsEnv>()
  .get('/', signedInSets.guard, (c) => c.json(signedInSets.of(c)))
  .get('/template', requireAuth(), validate('query', questionTemplateQuery), (c) => {
    const q = c.req.valid('query');
    return sendTemplate(c, q.format, q.lang);
  })
  .post(
    '/preview',
    requireAuth(),
    platformRateLimit('question-import', '30/min'),
    checksBody(async (_c, next) => next()),
    async (c) => {
      const file = await readQuestionFile(c, MAX);
      return c.json(previewSetFile(file.bytes, file.format, getAuth(c).locale));
    },
  )
  .post('/', requireAuth(), platformRateLimit('question-import', '30/min'), checksBody(createInput), idempotentCreate(), async (c) => {
    const input = c.get('setInput') as CreateInput;
    if ('file' in input)
      return c.json(
        await createQuestionSetFromFile(c.env, getAuth(c).userId, input.title, input.file, getAuth(c).locale, input.skipInvalid),
        201,
      );
    return c.json({ ...(await createQuestionSet(c.env, getAuth(c).userId, input.title, input.items)), skipped: 0 }, 201);
  })
  .get('/:iid', signedInSet.guard, validate('param', params.iid), async (c) => {
    const found = signedInSet.of(c);
    const internal = isInternalRecord(c.req.raw);
    // Opening it is a view, which ends a pending notice (SDD §22.97).
    if (found === undefined || (!internal && !(await recordView(c.env, found.seen)))) throw new AppError('common.errNotFound');
    const set = { ...found.set, clear_at: null };
    // The link's token and the pictures' addresses are secrets an AI tool never gets (docs/11 §3).
    const { mcp, userId } = getAuth(c);
    if (mcp !== null || internal) return c.json({ ...set, share: null, shared: set.share !== null });
    return c.json({ ...set, pictures: await pictureUrls(c.env, userId, set.items, found.pictures) });
  })
  // Whether it is shared, without the link: what the record of turning sharing off reads (docs/11 §8).
  .get('/:iid/share', signedInSet.guard, validate('param', params.iid), (c) => {
    const set = signedInSet.of(c)?.set;
    if (set === undefined) throw new AppError('common.errNotFound');
    c.header('Cache-Control', 'private, no-store');
    return c.json({ title: set.title, shared: set.share !== null });
  })
  // Puts a set back as it was, under its own id: how a change or a deletion made by an AI tool is taken back.
  .put(
    '/:iid',
    requireAuth(),
    platformRateLimit('question-sets', '60/min'),
    validate('param', params.iid),
    validate('json', questionSetPutBody, { limit: 'questionImport' }),
    async (c) => {
      const { title, items } = c.req.valid('json');
      return c.json(await putQuestionSet(c.env, getAuth(c).userId, c.req.valid('param').iid, title, items));
    },
  )
  .patch(
    '/:iid',
    requireAuth(),
    platformRateLimit('question-sets', '60/min'),
    validate('param', params.iid),
    validate('json', questionSetPatchBody, { limit: 'questionImport' }),
    async (c) => c.json(await updateQuestionSet(c.env, getAuth(c).userId, c.req.valid('param').iid, c.req.valid('json'))),
  )
  .delete('/:iid', requireAuth(), platformRateLimit('question-sets', '60/min'), validate('param', params.iid), noBody(), async (c) => {
    await deleteQuestionSet(c.env, getAuth(c).userId, c.req.valid('param').iid);
    return c.body(null, 204);
  })
  .post(
    '/:iid/items',
    requireAuth(),
    platformRateLimit('question-sets', '60/min'),
    validate('param', params.iid),
    validate('json', questionSetAppendItemsBody, { limit: 'questionImport' }),
    idempotentCreate(),
    async (c) => c.json(await appendQuestionSetItems(c.env, getAuth(c).userId, c.req.valid('param').iid, c.req.valid('json').items), 201),
  )
  .delete(
    '/:iid/items',
    requireAuth(),
    platformRateLimit('question-sets', '60/min'),
    validate('param', params.iid),
    validate('json', questionSetDeleteItemsBody),
    async (c) => c.json(await deleteQuestionSetItems(c.env, getAuth(c).userId, c.req.valid('param').iid, c.req.valid('json').item_ids)),
  )
  .put(
    '/:iid/progress',
    requireAuth(),
    platformRateLimit('question-sets', '60/min'),
    validate('param', params.iid),
    validate('json', questionSetProgressBody),
    async (c) => {
      const auth = getAuth(c);
      await saveProgress(c.env, auth.userId, c.req.valid('param').iid, c.req.valid('json'), auth.mcp === null ? 'app' : 'mcp');
      return c.body(null, 204);
    },
  )
  // No Idempotency-Key here: turning on twice gives the same link, and a stored answer would keep the token.
  .post(
    '/:iid/share',
    requireAuth(),
    platformRateLimit('question-sets', '60/min'),
    validate('param', params.iid),
    validate('json', questionSetShareBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await shareQuestionSet(c.env, getAuth(c).userId, c.req.valid('param').iid, c.req.valid('json').renew));
    },
  )
  .delete(
    '/:iid/share',
    requireAuth(),
    platformRateLimit('question-sets', '60/min'),
    validate('param', params.iid),
    noBody(),
    async (c) => {
      await unshareQuestionSet(c.env, getAuth(c).userId, c.req.valid('param').iid);
      return c.body(null, 204);
    },
  )
  .post(
    '/:iid/add-to-course',
    requireAuth(),
    platformRateLimit('question-import', '30/min'),
    validate('param', params.iid),
    validate('json', addToCourseBody),
    requireCourseRole(STAFF, (c) => (c.req as unknown as { valid(t: 'json'): { course_id: string } }).valid('json').course_id),
    requireActiveCourse(),
    idempotentCreate(),
    async (c) =>
      c.json(
        await addSetToCourse(
          c.env,
          getAuth(c).userId,
          c.req.valid('param').iid,
          getCourse(c).courseId,
          c.req.valid('json'),
          requestMeta(c),
        ),
        201,
      ),
  );

/** Counted before the link is looked up, so wrong and malformed links count as well. */
const linkLimit = platformRateLimit('shared-question-sets', '30/min');
/** One request per picture, so opening a set full of them must not use up the looks and saves. */
const pictureLimit = platformRateLimit('shared-set-picture', '120/min');

export const sharedQuestionSetRoutes = new Hono<AppEnv>()
  .use('*', async (c, next) => {
    await next();
    c.header('Cache-Control', 'private, no-store');
  })
  .post('/open', requireAuth(), linkLimit, validate('json', sharedSetBody), async (c) =>
    c.json(await openSharedSet(c.env, getAuth(c).userId, c.req.valid('json').token)),
  )
  .post('/picture', requireAuth(), pictureLimit, validate('json', sharedSetPictureBody), async (c) => {
    const { token, file_id } = c.req.valid('json');
    return c.json(await sharedSetPicture(c.env, getAuth(c).userId, token, file_id));
  })
  .post('/save', requireAuth(), linkLimit, validate('json', sharedSetBody), idempotentCreate(), async (c) =>
    c.json(await saveSharedSet(c.env, getAuth(c).userId, c.req.valid('json').token), 201),
  );

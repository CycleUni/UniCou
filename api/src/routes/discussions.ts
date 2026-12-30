/** /api/v1/courses/{cid}/discussions, /api/v1/discussions/*, /api/v1/courses/{cid}/messages/* (SDD §22.24; T-FBK-04, S-FBK-03). */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, isStaff, MEMBER, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { idempotentCreate } from '../middleware/idempotentCreate';
import { params, uuid } from '../schemas/common';
import {
  addReply,
  createTopic,
  deleteReply,
  deleteTopic,
  deletedReply,
  deletedTopic,
  deletedTopicCourse,
  restoreReply,
  restoreTopic,
  messageToRead,
  replyToRead,
  sendMessage,
  setMessagesOpen,
  threadRead,
  threadsRead,
  topicRead,
  topicsRead,
  updateTopic,
} from '../services/discussions/discussions';
import { requestMeta } from './helpers';

const title = z
  .string()
  .trim()
  .min(1, 'discuss.validation.titleRequired')
  .max(POLICY.DISCUSSION_TITLE_MAX, 'discuss.validation.titleTooLong');
const body = z.string().trim().max(POLICY.DISCUSSION_BODY_MAX, 'discuss.validation.bodyTooLong');
const text = z.object({
  body: z.string().trim().min(1, 'discuss.validation.replyRequired').max(POLICY.DISCUSSION_REPLY_MAX, 'discuss.validation.replyTooLong'),
});
const createBody = z.object({ title, body: body.default('') });
const updateBody = z
  .object({ title: title.optional(), body: body.optional(), replies_open: z.boolean().optional() })
  .refine((b) => Object.keys(b).length > 0, { error: 'common.validation.nothingToUpdate' });
const didParam = z.object({ did: uuid });
const replyParam = z.object({ did: uuid, replyId: uuid });
const byTopic = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, { resource: 'discussions', id: (c) => c.req.param('did') });
/** A deleted topic, for the roles that may delete it (requireCourseRole finds live ones only). */
const byDeletedTopic = requireCourseRole(STAFF, (c) => deletedTopicCourse(c.env, c.req.param('did') ?? ''));
const viewer = (c: Parameters<typeof getAuth>[0]) => ({ userId: getAuth(c).userId, staff: isStaff(getCourse(c).role) });

// What each route reads rides the sign-in check (SDD §22.77); its answer is used after the course role was checked. A query that
// does not parse is refused by the route's own validation.
const signedInTopics = signedInWith((db, _userId, c) => {
  const q = pageQuery.safeParse(c.req.query());
  return q.success ? topicsRead(db, c.req.param('cid') ?? '', q.data) : undefined;
});
const signedInTopic = signedInWith((db, userId, c) => topicRead(db, c.req.param('did') ?? '', userId));
const signedInReplyTo = signedInWith((db, userId, c) => replyToRead(db, c.req.param('did') ?? '', userId));
const signedInThreads = signedInWith((db, userId, c) => threadsRead(db, c.req.param('cid') ?? '', userId));
const signedInOwnThread = signedInWith((db, userId, c) => threadRead(db, c.req.param('cid') ?? '', userId, userId));
const signedInOwnMessage = signedInWith((db, userId, c) => messageToRead(db, c.req.param('cid') ?? '', userId, userId));
const signedInThread = signedInWith((db, userId, c) => threadRead(db, c.req.param('cid') ?? '', c.req.param('uid') ?? '', userId));
const signedInMessageTo = signedInWith((db, userId, c) => messageToRead(db, c.req.param('cid') ?? '', c.req.param('uid') ?? '', userId));

export const courseDiscussionRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/discussions',
    signedInTopics.guard,
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    validate('query', pageQuery),
    (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(signedInTopics.of(c));
    },
  )
  .post(
    '/:cid/discussions',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('discussions', '30/min'),
    validate('json', createBody),
    idempotentCreate(),
    async (c) => c.json(await createTopic(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )
  // Messages to the teacher: staff see every thread; a student has one thread, their own (:uid = themself).
  .get('/:cid/messages', signedInThreads.guard, validate('param', params.cid), requireCourseRole(STAFF), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInThreads.of(c));
  })
  .put(
    '/:cid/messages/open',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    validate('json', z.object({ open: z.boolean() })),
    async (c) => c.json(await setMessagesOpen(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json').open, requestMeta(c))),
  )
  // The student's own thread under `me`: for a caller that does not know its user id (an AI tool).
  .get('/:cid/messages/me', signedInOwnThread.guard, validate('param', params.cid), requireCourseRole(['student']), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInOwnThread.of(c)(false));
  })
  .post(
    '/:cid/messages/me',
    signedInOwnMessage.guard,
    validate('param', params.cid),
    requireCourseRole(['student']),
    requireActiveCourse(),
    platformRateLimit('messages', '30/min'),
    validate('json', text),
    idempotentCreate(),
    async (c) =>
      c.json(
        await sendMessage(c.env, getCourse(c).courseId, getAuth(c).userId, signedInOwnMessage.of(c), viewer(c), c.req.valid('json').body),
        201,
      ),
  )
  .get('/:cid/messages/:uid', signedInThread.guard, validate('param', params.cidUid), requireCourseRole(MEMBER), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInThread.of(c)(isStaff(getCourse(c).role)));
  })
  .post(
    '/:cid/messages/:uid',
    signedInMessageTo.guard,
    validate('param', params.cidUid),
    requireCourseRole(MEMBER),
    requireActiveCourse(),
    platformRateLimit('messages', '30/min'),
    validate('json', text),
    idempotentCreate(),
    async (c) =>
      c.json(
        await sendMessage(
          c.env,
          getCourse(c).courseId,
          c.req.valid('param').uid,
          signedInMessageTo.of(c),
          viewer(c),
          c.req.valid('json').body,
        ),
        201,
      ),
  );

export const discussionRoutes = new Hono<AppEnv>()
  .get('/:did', signedInTopic.guard, validate('param', didParam), byTopic(MEMBER), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInTopic.of(c)(isStaff(getCourse(c).role)));
  })
  .patch(
    '/:did',
    requireAuth(),
    validate('param', didParam),
    byTopic(STAFF),
    platformRateLimit('discussions', '30/min'),
    validate('json', updateBody),
    async (c) =>
      c.json(
        await updateTopic(c.env, c.req.valid('param').did, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)),
      ),
  )
  .delete('/:did', requireAuth(), validate('param', didParam), byTopic(STAFF), noBody(), async (c) => {
    await deleteTopic(c.env, c.req.valid('param').did, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
    return c.body(null, 204);
  })
  .post('/:did/restore', requireAuth(), validate('param', didParam), byDeletedTopic, noBody(), async (c) =>
    c.json(await restoreTopic(c.env, c.req.valid('param').did, getCourse(c).courseId, getAuth(c).userId, requestMeta(c))),
  )
  // What was deleted, for whoever may put it back.
  .get('/:did/deleted', requireAuth(), validate('param', didParam), byDeletedTopic, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await deletedTopic(c.env, c.req.valid('param').did));
  })
  .post(
    '/:did/replies',
    signedInReplyTo.guard,
    validate('param', didParam),
    byTopic(MEMBER),
    requireActiveCourse(),
    platformRateLimit('discussion-replies', '30/min'),
    validate('json', text),
    idempotentCreate(),
    async (c) => c.json(await addReply(c.env, c.req.valid('param').did, signedInReplyTo.of(c), viewer(c), c.req.valid('json').body), 201),
  )
  .delete('/:did/replies/:replyId', requireAuth(), validate('param', replyParam), byTopic(MEMBER), noBody(), async (c) => {
    const { did, replyId } = c.req.valid('param');
    await deleteReply(c.env, getCourse(c).courseId, did, replyId, viewer(c), requestMeta(c));
    return c.body(null, 204);
  })
  .post('/:did/replies/:replyId/restore', requireAuth(), validate('param', replyParam), byTopic(MEMBER), noBody(), async (c) => {
    const { did, replyId } = c.req.valid('param');
    return c.json(await restoreReply(c.env, getCourse(c).courseId, did, replyId, viewer(c), requestMeta(c)));
  })
  .get('/:did/replies/:replyId/deleted', requireAuth(), validate('param', replyParam), byTopic(MEMBER), async (c) => {
    const { did, replyId } = c.req.valid('param');
    c.header('Cache-Control', 'private, no-store');
    return c.json(await deletedReply(c.env, getCourse(c).courseId, did, replyId, viewer(c)));
  });

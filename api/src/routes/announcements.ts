/** /api/v1/courses/{cid}/announcements, /api/v1/announcements/* (SDD §9.2, announcements; T-FBK-01, S-FBK-01, C-FBK-01). */
import { idempotentCreate } from '../middleware/idempotentCreate';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, isStaff, MEMBER, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import {
  announcementCourseId,
  createAnnouncement,
  deleteAnnouncement,
  getAnnouncement,
  listAnnouncements,
  markAllRead,
  markRead,
  updateAnnouncement,
} from '../services/announcements/announcements';
import { examCourseOnly } from '../services/seb/examScope';
import { requestMeta } from './helpers';

const title = z
  .string()
  .trim()
  .min(1, 'announce.validation.titleRequired')
  .max(POLICY.ANNOUNCEMENT_TITLE_MAX, 'announce.validation.titleTooLong');
const body = z.string().max(POLICY.ANNOUNCEMENT_BODY_MAX, 'announce.validation.bodyTooLong');
const attachmentIds = z.array(uuid).max(POLICY.ANNOUNCEMENT_ATTACH_MAX, 'announce.validation.tooManyAttachments').optional();
const createBody = z.object({ title, body: body.default(''), attachment_ids: attachmentIds });
const updateBody = z
  .object({ rev: z.number().int().min(0), title: title.optional(), body: body.optional(), attachment_ids: attachmentIds })
  .refine((b) => Object.keys(b).some((k) => k !== 'rev'), { error: 'common.validation.nothingToUpdate' });
const nidParam = z.object({ nid: uuid });
const byAnnouncement = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, (c) => announcementCourseId(c.env, c.req.param('nid') ?? ''));
const viewer = (c: Parameters<typeof getAuth>[0]) => ({ userId: getAuth(c).userId, staff: isStaff(getCourse(c).role) });

export const courseAnnouncementRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/announcements',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    validate('query', pageQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await listAnnouncements(c.env, getCourse(c).courseId, viewer(c), c.req.valid('query')));
    },
  )
  .post(
    '/:cid/announcements',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('announcements', '30/min'),
    validate('json', createBody),
    idempotentCreate(),
    async (c) =>
      c.json(await createAnnouncement(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )
  .put(
    '/:cid/announcements/read',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    platformRateLimit('announcements-read', '60/min'),
    noBody(),
    async (c) => {
      await markAllRead(c.env, getCourse(c).courseId, getAuth(c).userId);
      return c.body(null, 204);
    },
  );

export const announcementRoutes = new Hono<AppEnv>()
  .get('/:nid', requireAuth(), validate('param', nidParam), byAnnouncement(MEMBER), async (c) => {
    // An open-book exam session (docs/05-seb-api.md §7.1) reads its exam's course's announcements only.
    examCourseOnly(getAuth(c).exam, getCourse(c).courseId);
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAnnouncement(c.env, c.req.valid('param').nid, viewer(c)));
  })
  .patch(
    '/:nid',
    requireAuth(),
    validate('param', nidParam),
    byAnnouncement(STAFF),
    platformRateLimit('announcements', '30/min'),
    validate('json', updateBody),
    async (c) => c.json(await updateAnnouncement(c.env, c.req.valid('param').nid, getAuth(c).userId, c.req.valid('json'), requestMeta(c))),
  )
  .delete(
    '/:nid',
    requireAuth(),
    validate('param', nidParam),
    byAnnouncement(STAFF),
    platformRateLimit('announcements', '30/min'),
    noBody(),
    async (c) => {
      await deleteAnnouncement(c.env, c.req.valid('param').nid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .put(
    '/:nid/read',
    requireAuth(),
    validate('param', nidParam),
    byAnnouncement(MEMBER),
    platformRateLimit('announcements-read', '60/min'),
    noBody(),
    async (c) => {
      await markRead(c.env, c.req.valid('param').nid, getAuth(c).userId);
      return c.body(null, 204);
    },
  );

/** Running a class: opening and closing, attendance and schedules (docs/11-mcp-server.md §4). */
import { only, reads, type Change, type McpCall, type McpWrite, type Row } from './types';

const SCOPE = ['teacher:live'] as const;
const nameOf = (f: Row): string => (typeof f.display_name === 'string' ? f.display_name : '');

const activity = { path: '/activities/{1}' };
/** What reaches the class at once, and is not taken back: closing again is a different act. */
const activityLive = (fields: readonly string[]): McpWrite => ({ target: 'live', action: 'edit', fields, read: activity });
/** A new round of a question that is being played. */
const activityRound = { target: 'live', action: 'create', fields: ['title'], read: activity } satisfies McpWrite;

const sheetFields = ['title', 'mode', 'status', 'on_time_min', 'late_min', 'record_late', 'code_required', 'show_on_home'];
const sheet = { path: '/attendance/{1}' };
const sheetLive: McpWrite = { target: 'live', action: 'edit', fields: ['title', 'status'], read: sheet };

const scheduleFields = ['start_date', 'end_date', 'weekdays', 'time_of_day', 'on_time_min', 'late_min', 'record_late', 'auto_open'];
const schedule = {
  target: 'schedule',
  fields: scheduleFields,
  title: (f: Row) => `${String(f.start_date)} – ${String(f.end_date)} ${String(f.time_of_day)}`,
} satisfies Partial<McpWrite>;

const windowFields = ['extra_sec', 'multiplier_pct', 'makeup_starts_at', 'makeup_ends_at', 'reason', 'note'];
const window_ = {
  target: 'live',
  fields: [...windowFields, 'display_name'],
  read: { path: '/activities/{1}/windows', list: 'results', key: 'user_id', id: '{2}' },
  title: nameOf,
} satisfies Partial<McpWrite>;
const windowPath = ({ ids }: Change) => `/activities/${ids[0]}/windows/${ids[1]}`;

/** A switch or an action of the class channel: its state is not stored, so there is nothing to read before. */
const channel = (did: string, fields: readonly string[] = []): McpWrite => ({
  target: 'live',
  action: 'edit',
  fields,
  told: () => ({ did }),
});

const call = (method: McpCall['method'], path: string, write: McpWrite, body?: McpCall['body']): McpCall => ({
  scopes: SCOPE,
  method,
  path,
  write,
  ...(body === undefined ? {} : { body }),
});

/** Coordinates come from a teacher's device, never from an AI tool. */
const noPlace = (body: Row): Row | null => (body.center === undefined && body.radius_m === undefined ? body : null);
/** Sheets and schedules that check the place are made in the app. */
const noGps = (body: Row): Row | null => (body.mode === 'gps' ? null : noPlace(body));

export const LIVE_CALLS: readonly McpCall[] = [
  ...reads(
    'teacher:live',
    '/courses/{id}',
    '/courses/{id}/live',
    '/activities/{id}',
    '/activities/{id}/windows',
    '/activities/{id}/monitor',
    '/courses/{id}/attendance',
    '/attendance/{id}',
    '/attendance/{id}/records',
    '/attendance/{id}/records/{id}',
    '/courses/{id}/attendance-schedules',
    '/attendance-schedules/{id}',
    '/courses/{id}/class-sessions',
    '/courses/{id}/class-sessions/{id}/report',
  ),

  // ── questions and exams ──
  call('POST', '/activities/{id}/open', activityLive(['title', 'status'])),
  call('POST', '/activities/{id}/close', activityLive(['title', 'status'])),
  call('POST', '/activities/{id}/reset', activityLive(['title', 'status', 'run_no'])),
  call('PATCH', '/activities/{id}/live', {
    ...activityLive(['title', 'revealed', 'show_names', 'allow_revise', 'ends_at']),
    // A key or answer that was seen, and time that was given, stay.
    undo: ({ ids, sent, before }) => {
      const back = Object.keys(sent).every((k) => k === 'show_names' || k === 'allow_revise');
      return back && before !== null
        ? { method: 'PATCH', path: `/activities/${ids[0]}/live`, body: only(before, Object.keys(sent)) }
        : null;
    },
  }),
  call('POST', '/activities/{id}/rounds', { ...activityRound, told: ({ sent }) => ({ did: sent.action }) }),
  call('POST', '/activities/{id}/transfer/push', { ...activityRound, told: () => ({ did: 'follow_up' }) }),
  call('POST', '/courses/{id}/quick', { target: 'live', action: 'create', fields: ['title'], read: { path: '/activities/{new}' } }),
  call('POST', '/activities/{id}/keep-images', { ...activityLive(['title', 'images_expire_at']), target: 'activity' }),

  // ── individual exam time ──
  call('PUT', '/activities/{id}/windows/{id}', {
    ...window_,
    action: 'edit',
    async undo(c) {
      if (c.before === null) return { method: 'DELETE', path: windowPath(c) };
      let rev = typeof c.rawAfter?.rev === 'number' ? c.rawAfter.rev : undefined;
      if (rev === undefined) {
        const { results } = (await c.read(`/activities/${c.ids[0]}/windows`)) as { results?: { user_id: string; rev: number }[] };
        rev = results?.find((w) => w.user_id === c.ids[1])?.rev;
      }
      return rev === undefined ? null : { method: 'PUT', path: windowPath(c), body: { ...only(c.before, windowFields), rev } };
    },
  }),
  call('DELETE', '/activities/{id}/windows/{id}', {
    ...window_,
    action: 'delete',
    undo: (c) => (c.before === null ? null : { method: 'PUT', path: windowPath(c), body: only(c.before, windowFields) }),
  }),
  call('POST', '/activities/{id}/windows:bulk', {
    ...{ target: 'live', action: 'edit', fields: windowFields },
    told: ({ answer }) => ({ students: (answer.results as Row[]).map(nameOf) }),
  }),

  // ── attendance ──
  call(
    'POST',
    '/courses/{id}/attendance',
    {
      target: 'attendance',
      action: 'create',
      fields: sheetFields,
      read: { path: '/attendance/{new}' },
      undo: ({ answer }) => ({ method: 'DELETE', path: `/attendance/${String(answer.id)}` }),
    },
    // Opening is a call of its own.
    (body) => (noGps(body) === null ? null : { ...body, open: false }),
  ),
  call('PATCH', '/attendance/{id}', {
    target: 'attendance',
    action: 'edit',
    fields: [...sheetFields, 'radius_m'],
    read: sheet,
    async undo({ ids, sent, before, rawAfter, read }) {
      if (before === null) return null;
      const keys = Object.keys(sent).filter((k) => k !== 'rev');
      const path = `/attendance/${ids[0]}`;
      // The switch alone needs no rev, and may be turned at any time; the settings only before the sheet opens.
      const rev = keys.every((k) => k === 'show_on_home')
        ? {}
        : { rev: typeof rawAfter?.rev === 'number' ? rawAfter.rev : (await read(path)).rev };
      return { method: 'PATCH', path, body: { ...only(before, keys), ...rev } };
    },
  }),
  call('DELETE', '/attendance/{id}', {
    target: 'attendance',
    action: 'delete',
    fields: sheetFields,
    read: sheet,
    undo: ({ ids }) => ({ method: 'POST', path: `/attendance/${ids[0]}/restore` }),
  }),
  call('POST', '/attendance/{id}/open', sheetLive, noPlace),
  call('POST', '/attendance/{id}/close', sheetLive),
  call(
    'PATCH',
    '/attendance/{id}/records/{id}',
    {
      target: 'attendance',
      action: 'edit',
      fields: ['display_name', 'status', 'leave_type'],
      read: { path: '/attendance/{1}/records/{2}' },
      title: nameOf,
      undo: ({ ids, before, answer }) =>
        before === null
          ? null
          : {
              method: 'PATCH',
              path: `/attendance/${ids[0]}/records/${ids[1]}`,
              body: { rev: answer.rev, ...only(before, before.status === 'leave' ? ['status', 'leave_type'] : ['status']) },
            },
    },
    // Confirming a location needs the map.
    (body) => (body.gps_flag === undefined ? body : null),
  ),

  // ── schedules ──
  call(
    'POST',
    '/courses/{id}/attendance-schedules',
    {
      ...schedule,
      action: 'create',
      read: { path: '/attendance-schedules/{new}' },
      undo: ({ answer }) => ({ method: 'DELETE', path: `/attendance-schedules/${String(answer.id)}` }),
    },
    noGps,
  ),
  call('PATCH', '/attendance-schedules/{id}', {
    ...schedule,
    action: 'edit',
    read: { path: '/attendance-schedules/{1}' },
    undo: ({ ids, before }) =>
      before === null ? null : { method: 'PATCH', path: `/attendance-schedules/${ids[0]}`, body: only(before, ['auto_open']) },
  }),
  call('DELETE', '/attendance-schedules/{id}', {
    ...schedule,
    action: 'delete',
    read: { path: '/attendance-schedules/{1}' },
    undo: ({ ids }) => ({ method: 'POST', path: `/attendance-schedules/${ids[0]}/restore` }),
  }),

  // ── the class itself ──
  call('POST', '/courses/{id}/class-sessions/current/end', channel('class_end')),
  call('POST', '/courses/{id}/draws', { target: 'live', action: 'create', fields: ['scope', 'requested'], told: () => ({ did: 'draw' }) }),
  call('PUT', '/courses/{id}/live-feedback', channel('feedback', ['open'])),
  call('POST', '/courses/{id}/live-feedback/reset', channel('feedback_reset')),
  call('POST', '/courses/{id}/live-feedback/pulse', channel('pulse')),
  call('POST', '/courses/{id}/live-feedback/pulse/end', channel('pulse_end')),
  call('PUT', '/courses/{id}/live-qa', channel('qa', ['open'])),
  call('POST', '/courses/{id}/live-qa/clear', channel('qa_clear')),
  // Only the flags: the wall is never stored, so the text of a question is not written down either.
  call('PATCH', '/courses/{id}/live-qa/questions/{id}', {
    ...channel('qa_question', ['answered', 'pinned', 'hidden']),
    undo: ({ ids, sent }) => ({
      method: 'PATCH',
      path: `/courses/${ids[0]}/live-qa/questions/${ids[1]}`,
      body: Object.fromEntries(Object.entries(sent).map(([k, v]) => [k, v !== true])),
    }),
  }),
];

/** How many round trips a tool waits for: reads that need nothing from each other go out together, and nothing is read twice. */
import { describe, expect, it } from 'vitest';
import { ToolError, type ToolApi } from '../src/tools/api';
import { together } from '../src/tools/many';
import type { Row } from '../src/tools/shape';
import { classroomApi, ID, runTool, twice } from './fake';

/** Every answer takes one tick of a clock of its own; `waits` is how many ticks passed, so calls sent together count once. */
function slow(api: ToolApi) {
  let waits = 0;
  let round: Promise<void> | undefined;
  const get: ToolApi['get'] = async (path, query) => {
    round ??= new Promise((resolve) =>
      setTimeout(() => {
        waits++;
        round = undefined;
        resolve();
      }, 5),
    );
    await round;
    return api.get(path, query);
  };
  return { api: { ...api, get }, waits: () => waits };
}

const course = { [`GET /courses/${ID(1)}`]: { title: 'C', rev: 1, student_count: 2 } };

describe('reads that need nothing from each other', () => {
  it.each<[string, Row, Record<string, Row>]>([
    ['get_my_settings', {}, { 'GET /me': {}, 'GET /notifications/preferences': { push_enabled: true } }],
    [
      'get_released_question',
      { activity_id: ID(2) },
      { [`GET /activities/${ID(2)}`]: { items: [] }, [`GET /activities/${ID(2)}/my-response`]: { results: [] } },
    ],
    ['renew_invitations', { course_id: ID(1) }, { ...course, [`GET /courses/${ID(1)}/members`]: { invites: {} } }],
    ['freeze_roster', { course_id: ID(1) }, { ...course, [`GET /courses/${ID(1)}/roster-freeze`]: { frozen: null } }],
    ['delete_all_groups', { course_id: ID(1) }, { ...course, [`GET /courses/${ID(1)}/groups`]: { groups: [], ungrouped: [] } }],
    ['send_message_to_teacher', { course_id: ID(1), body: 'b' }, { ...course, [`GET /courses/${ID(1)}/messages/me`]: { open: true } }],
    [
      'update_grade_scheme',
      { course_id: ID(1), late_credit: 50 },
      { ...course, [`GET /courses/${ID(1)}/grade-scheme`]: { weights: {}, attendance: {} } },
    ],
  ])('%s waits once', async (name, args, answers) => {
    const { api, waits } = slow(classroomApi(answers).api);
    await runTool(name, args, api);
    expect(waits()).toBe(1);
  });

  it('tell the failure that would have come first', async () => {
    const late = new Promise((_, reject) => setTimeout(reject, 5, new ToolError('first', 404)));
    await expect(together(late, Promise.reject(new ToolError('second', 500)))).rejects.toThrow('first');
  });
});

describe('a call the user agreed to', () => {
  it('writes with what it was shown, without reading it again', async () => {
    const { api, calls } = classroomApi({ ...course, PATCH: { title: 'New' } });
    await twice('update_course', { course_id: ID(1), title: 'New' }, api);
    // Shown in the first call, and once more in the second before the code is compared.
    expect(calls.map(([method]) => method)).toEqual(['GET', 'GET', 'PATCH']);
  });

  it('reads anew after it has changed something', async () => {
    const members = { results: [{ user_id: ID(3), display_name: 'S', student_no: '1' }] };
    const { api, calls } = classroomApi({
      ...course,
      [`GET /courses/${ID(1)}/members`]: members,
      PATCH: {},
    });
    await twice('update_student', { course_id: ID(1), user_id: ID(3), student_no: '2' }, api);
    expect(calls.at(-1)?.[0]).toBe('GET');
  });
});

/** Every call an AI tool may make. One file per area. A read may be listed under several scopes, a write only once. */
import { ADMIN_CALLS } from './admin';
import { CONTENT_CALLS } from './content';
import { GRADE_CALLS } from './grades';
import { LIVE_CALLS } from './live';
import { ME_CALLS } from './me';
import { MESSAGE_CALLS } from './messages';
import { ROSTER_CALLS } from './roster';
import { STUDENT_CALLS } from './student';
import { TEACHER_CALLS } from './teacher';
import { TIMETABLE_CALLS } from './timetable';
import type { McpCall } from './types';
import { UPLOAD_CALLS } from './uploads';

export const MCP_CALLS: readonly McpCall[] = [
  ...TIMETABLE_CALLS,
  ...ME_CALLS,
  ...UPLOAD_CALLS,
  ...STUDENT_CALLS,
  ...TEACHER_CALLS,
  ...CONTENT_CALLS,
  ...LIVE_CALLS,
  ...GRADE_CALLS,
  ...ROSTER_CALLS,
  ...MESSAGE_CALLS,
  ...ADMIN_CALLS,
];

import { adminTools } from './admin';
import { courseTools } from './courses';
import type { Tool } from './define';
import { contentTools } from './content';
import { gradeTools } from './grades';
import { liveTools } from './live';
import { manageTools } from './manage';
import { meTools } from './me';
import { messageTools } from './messages';
import { pictureTools } from './pictures';
import { rosterTools } from './roster';
import { studentTools } from './student';
import { teacherTools } from './teacher';
import { timetableTools } from './timetable';
import { workTools } from './work';

/** Every tool there is (docs/11 §4). A connection sees those one of its scopes covers. */
export const TOOLS: readonly Tool[] = [
  ...timetableTools,
  ...meTools,
  ...pictureTools,
  ...courseTools,
  ...studentTools,
  ...workTools,
  ...teacherTools,
  ...contentTools,
  ...liveTools,
  ...gradeTools,
  ...rosterTools,
  ...messageTools,
  ...adminTools,
  ...manageTools,
];

import { adminTools } from './admin';
import { courseTools } from './courses';
import type { Tool } from './define';
import { studentTools } from './student';
import { teacherTools } from './teacher';

/** Every tool there is (docs/11 §4). A connection sees those one of its scopes covers. */
export const TOOLS: readonly Tool[] = [...courseTools, ...studentTools, ...teacherTools, ...adminTools];

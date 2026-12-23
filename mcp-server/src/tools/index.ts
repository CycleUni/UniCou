import type { McpKind } from '../../../api/src/mcp/contract';
import { adminTools } from './admin';
import type { Tool } from './define';
import { studentTools } from './student';
import { teacherTools } from './teacher';

/** Every tool there is (docs/11 §4). */
export const TOOLS: Record<McpKind, readonly Tool[]> = { student: studentTools, teacher: teacherTools, admin: adminTools };

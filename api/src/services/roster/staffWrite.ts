/** Giving someone a staff seat: the course's write lock, then the seat, its audit row and the cache versions in one statement. */
import type { SQLWrapper } from 'drizzle-orm';
import type { Database } from '../../db';
import { courseNs, userCoursesNs } from '../courses/courses';
import { oneWrite } from '../courses/oneWrite';
import { isCapacityExceeded, lockCourse, staffCheck, staffLimit } from './capacity';

/** 409 courses.errStaffLimit (nothing written) when [userId] would exceed COURSE_STAFF_MAX. */
export async function staffWrite(db: Database, writes: readonly SQLWrapper[], cid: string, userId: string): Promise<void> {
  try {
    await oneWrite(db, writes, {
      first: lockCourse(cid),
      checks: [staffCheck(cid, userId)],
      bump: [userCoursesNs(userId), courseNs(cid)],
    });
  } catch (e) {
    if (isCapacityExceeded(e, 'staff')) throw staffLimit();
    throw e;
  }
}

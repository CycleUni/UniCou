/** Read of activity_explain shared by the Worker and CourseLive (SDD §22.54.3). Opening a question reads it; answering never does. */
import { eq } from 'drizzle-orm';
import type { Database } from '../../db';
import { activityExplain } from '../../db/explain';

export const reasonStmt = (db: Database, activityId: string) =>
  db.select({ id: activityExplain.activityId }).from(activityExplain).where(eq(activityExplain.activityId, activityId)).limit(1);

export async function asksReason(db: Database, activityId: string): Promise<boolean> {
  return (await reasonStmt(db, activityId)).length > 0;
}

/** Read of activity_learning shared by the Worker and CourseLive (SDD §22.49). Opening a question reads it; answering never does. */
import { eq } from 'drizzle-orm';
import type { Database } from '../../db';
import { activityLearning } from '../../db/learning';

export const confidenceStmt = (db: Database, activityId: string) =>
  db.select({ confidence: activityLearning.confidence }).from(activityLearning).where(eq(activityLearning.activityId, activityId)).limit(1);

export async function collectsConfidence(db: Database, activityId: string): Promise<boolean> {
  const [row] = await confidenceStmt(db, activityId);
  return row?.confidence === true;
}

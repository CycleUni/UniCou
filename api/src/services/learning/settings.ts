/** Read of activity_learning shared by the Worker and CourseLive (SDD §22.49). Opening a question reads it; answering never does. */
import { eq } from 'drizzle-orm';
import type { Database } from '../../db';
import { activityLearning } from '../../db/learning';

export async function collectsConfidence(db: Database, activityId: string): Promise<boolean> {
  const [row] = await db
    .select({ confidence: activityLearning.confidence })
    .from(activityLearning)
    .where(eq(activityLearning.activityId, activityId))
    .limit(1);
  return row?.confidence === true;
}

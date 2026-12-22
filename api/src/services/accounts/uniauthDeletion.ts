/**
 * The person deleted their CycleUni account (SDD §22.39): delete it here too. It cannot be refused, so courses they are the
 * primary teacher of are archived first instead of blocking it. Two callers: the `account.deleted` event, and a refresh
 * for which UniAuth answers that the account is deleted (the event was lost). Safe to run again.
 */
import type { Env } from '../../env';
import { archiveCoursesOfDeletedTeacher } from '../courses/lifecycle';
import { deleteAccount } from './deletion';

export async function deleteAccountOfUniauth(env: Env, userId: string): Promise<void> {
  await archiveCoursesOfDeletedTeacher(env, userId);
  await deleteAccount(env, userId, {}, { ownedCoursesArchived: true });
}

/** Stored SEB settings of an activity, and the keys derived from them. */
import { eq } from 'drizzle-orm';
import type { Env } from '../../env';
import { sebDb, sebSettings, type SebDb } from '../../db/seb';
import { buildConfig, sebOptions, type SebOptions } from './config';
import { configKeyOf } from './keys';
import type { PDict } from './plist';
import { tatOptions, type TatOptions } from './tat';

export type SebMode = 'off' | 'record' | 'required';
export type SebVerify = 'config_key' | 'browser_exam_key' | 'either' | 'both';

export interface SebSettings {
  activityId: string;
  mode: SebMode;
  verify: SebVerify;
  bek: string[];
  templateXml: string | null;
  options: SebOptions;
  quitHash: string | null;
  /** Windows Take a Test for the same activity. */
  tat: TatOptions;
  /** One-time nonce on every protected request (nonce.ts). */
  strictNonce: boolean;
  /** Classroom network ranges (network.ts); empty = no restriction. */
  ipAllow: string[];
  /** The sealed proctor password (staff.ts proctorPassword), or null: the files are not encrypted. */
  proctorSealed: string | null;
  updatedAt: number;
}

/** Where the proctor password is sealed (lib/crypto sealSecret; re-sealed on a SECRET_KEY rotation, schools/reseal.ts). */
export const PROCTOR_PASSWORD_INFO = 'seb-proctor-password-v1';

export async function loadSettings(env: Env, activityId: string): Promise<SebSettings | null> {
  const [row] = await settingsStmt(sebDb(env.UNICOU_DB), activityId);
  return row === undefined ? null : settingsOf(row);
}

export const settingsStmt = (db: SebDb, activityId: string) => db.select().from(sebSettings).where(eq(sebSettings.activityId, activityId));

export function settingsOf(row: typeof sebSettings.$inferSelect): SebSettings {
  return {
    activityId: row.activityId,
    mode: row.mode,
    verify: row.verify,
    bek: JSON.parse(row.bekJson) as string[],
    templateXml: row.templateXml,
    options: sebOptions.parse(JSON.parse(row.optionsJson)),
    quitHash: row.quitHash,
    tat: tatOptions.parse({ ...(JSON.parse(row.tatOptionsJson) as object), mode: row.tatMode }),
    strictNonce: row.strictNonce,
    ipAllow: JSON.parse(row.ipAllowJson) as string[],
    proctorSealed: row.proctorPasswordSealed,
    updatedAt: row.updatedAt,
  };
}

export function generatedConfig(s: SebSettings, origin: string, courseId: string, loginCode: string | null = null): PDict {
  return buildConfig({
    loginCode,
    templateXml: s.templateXml,
    options: s.options,
    quitHash: s.quitHash,
    origin,
    courseId,
    activityId: s.activityId,
  });
}

// The Config Key only changes with the settings and the site's origin, so each isolate remembers the last few.
const keyCache = new Map<string, string>();

export async function configKeyFor(s: SebSettings, origin: string, courseId: string): Promise<string> {
  const id = `${s.activityId}|${s.updatedAt}|${origin}`;
  const hit = keyCache.get(id);
  if (hit !== undefined) return hit;
  const key = await configKeyOf(generatedConfig(s, origin, courseId));
  if (keyCache.size > 200) keyCache.clear();
  keyCache.set(id, key);
  return key;
}

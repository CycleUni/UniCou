import { z } from 'zod';
import { sebOptions } from '../services/seb/config';
import { browserChecks } from '../services/seb/browser';
import { tatOptions } from '../services/seb/tat';

const V = 'seb.validation';
const bek = z
  .string(V)
  .trim()
  .toLowerCase()
  .regex(/^[0-9a-f]{64}$/, V);

export const sebSettingsBody = z.object({
  mode: z.enum(['off', 'record', 'required'], V),
  verify: z.enum(['config_key', 'browser_exam_key', 'either', 'both'], V).default('config_key'),
  bek: z.array(bek, V).max(20, V).default([]),
  options: sebOptions.default({}),
  take_a_test: tatOptions.default(tatOptions.parse({})),
  browser_checks: browserChecks.default(browserChecks.parse({})),
  /** Absent keeps the stored one, null removes it. */
  quit_password: z.string(V).min(1, V).max(100, V).nullable().optional(),
  /**
   * The password every generated `.seb` is encrypted with (`pswd`); absent keeps the stored one, null removes it.
   * Printable ASCII only: RNCryptor's version 2, which SEB for macOS reads, counted a password's characters, not its
   * bytes, so other characters would not open the file everywhere.
   */
  proctor_password: z
    .string(V)
    .min(4, V)
    .max(100, V)
    .regex(/^[\x20-\x7e]+$/, V)
    .nullable()
    .optional(),
});

/** The base64 of a `.seb` (an encrypted one needs its password). ≈ 1 MB of file is far more than any settings file. */
export const sebTemplateBody = z.object({
  file: z.string(V).min(1, V).max(1_400_000, V),
  password: z.string(V).max(200, V).optional(),
});

export const sebExemptBody = z.object({ exempt: z.boolean(V) });

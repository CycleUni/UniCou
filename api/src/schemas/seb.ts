import * as z from 'zod';
import { sebOptions } from '../services/seb/config';
import { tatOptions } from '../services/seb/tat';
import { isCidr } from '../services/seb/network';

const V = 'seb.validation';
const bek = z
  .string(V)
  .trim()
  .toLowerCase()
  .regex(/^[0-9a-f]{64}$/, V);

/** A classroom network range: IPv4 or IPv6 CIDR (`10.0.0.0/8`, `2001:db8::/32`). */
const cidr = z.string(V).trim().toLowerCase().max(60, V).refine(isCidr, V);

export const sebSettingsBody = z.object({
  mode: z.enum(['off', 'record', 'required'], V),
  verify: z.enum(['config_key', 'browser_exam_key', 'either', 'both'], V).default('config_key'),
  bek: z.array(bek, V).max(20, V).default([]),
  options: sebOptions.default({}),
  take_a_test: tatOptions.default(tatOptions.parse({})),
  /**
   * The SEB page's standard level is the exam monitor (SDD §22.28): its switch and its full-screen option, kept in the exam's
   * own settings (migration 0001_init.sql). Absent leaves them as they are.
   */
  monitor: z
    .strictObject(
      {
        enabled: z.boolean(V),
        fullscreen: z.boolean(V).default(false),
        /** Absent keeps what is stored. */
        cover_on_blur: z.boolean(V).optional(),
        watermark: z.boolean(V).optional(),
      },
      V,
    )
    .optional(),
  /**
   * A fresh server-issued nonce under the SEB hash on every protected request (docs/05-seb-api.md §2.7). Off unless
   * asked for: after a minute's pause the next request is refused once and resent (one more paid request), Take a Test
   * cannot carry it, and the JavaScript API path (macOS, iOS) is unconfirmed on a real SEB.
   */
  strict_nonce: z.boolean(V).default(false),
  /** Students' protected requests must come from these ranges (§2.8); empty = anywhere, since only the teacher knows the room's network. */
  ip_allow: z.array(cidr, V).max(50, V).default([]),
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

/**
 * Windows "Take a Test" (docs/05-seb-api.md §8). It has no key a server can check, so the web app inside it reports
 * `SecureBrowser.security.isEnvironmentSecure` in a header and the server only records or relies on that report. A
 * student who knows the header can send it from any browser: this is a deterrent and a record, not a lock.
 */
import { z } from 'zod';

const V = 'seb.validation';

export const tatOptions = z.object({
  mode: z.enum(['off', 'record', 'required'], V).default('off'),
  /** Always on: without `#enforceLockdown` the test is an ordinary window. Older Apps still send it, and stored rows can say false. */
  enforce_lockdown: z
    .boolean(V)
    .default(true)
    .transform(() => true),
  text_suggestions: z.boolean(V).default(false),
  printing: z.boolean(V).default(false),
  screen_capture: z.boolean(V).default(false),
});
export type TatOptions = z.output<typeof tatOptions>;

export const TAT_DEFAULTS: TatOptions = tatOptions.parse({});

export const H_TAT = 'x-unicou-tat';

/** The link that opens the exam page in Take a Test (`ms-edu-secureassessment:<URL>#enforceLockdown&…`). */
export function tatLaunchUrl(startUrl: string, o: TatOptions): string {
  const parts = [
    'enforceLockdown',
    o.text_suggestions ? 'enableTextSuggestions' : null,
    o.printing ? 'requirePrinting' : null,
    o.screen_capture ? 'enableScreenCapture' : null,
  ].filter((p): p is string => p !== null);
  return `ms-edu-secureassessment:${startUrl}#${parts.join('&')}`;
}

export type TatVerdict = { ok: true } | { ok: false; reason: 'tat.required' | 'tat.insecure' };

/** `secure`: the page asked Take a Test and it said the environment is locked down. `insecure`: it said it is not. */
export function verifyTat(header: string | undefined): TatVerdict {
  if (header === 'secure') return { ok: true };
  return { ok: false, reason: header === 'insecure' ? 'tat.insecure' : 'tat.required' };
}

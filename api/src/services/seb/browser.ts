/**
 * Checks made in an ordinary browser (docs/05-seb-api.md §9). The exam page watches for the usual signs that a student
 * left the exam (another tab or window in front, leaving full screen, copying, pasting, the context menu) and reports
 * them. The server records them for the teacher; nothing here blocks a student, and a student who controls the
 * browser can suppress or invent reports, so they are evidence for the teacher, not proof.
 */
import { z } from 'zod';

const V = 'seb.validation';

export const BROWSER_KINDS = ['tab_switch', 'fullscreen_exit', 'clipboard', 'context_menu'] as const;
export type BrowserKind = (typeof BROWSER_KINDS)[number];

export const browserChecks = z.object({
  enabled: z.boolean(V).default(false),
  tab_switch: z.boolean(V).default(true),
  fullscreen: z.boolean(V).default(false),
  clipboard: z.boolean(V).default(true),
  context_menu: z.boolean(V).default(true),
});
export type BrowserChecks = z.output<typeof browserChecks>;

export const BROWSER_DEFAULTS: BrowserChecks = browserChecks.parse({});

export const browserEventBody = z.object({ kind: z.enum(BROWSER_KINDS, V) });

/** Whether a report of this kind is wanted under these settings. */
export function wants(b: BrowserChecks, kind: BrowserKind): boolean {
  if (!b.enabled) return false;
  return kind === 'tab_switch'
    ? b.tab_switch
    : kind === 'fullscreen_exit'
      ? b.fullscreen
      : kind === 'clipboard'
        ? b.clipboard
        : b.context_menu;
}

export const browserReason = (kind: BrowserKind) => `browser.${kind}`;

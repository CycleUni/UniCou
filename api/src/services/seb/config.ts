/**
 * The settings a student's SEB starts with, generated for one activity (docs/05-seb-api.md §5). It starts from the
 * uploaded template (or nothing), then sets what the exam needs: the start and quit pages, key sending and the URL
 * filter; the teacher's options override only when set.
 */
import { z } from 'zod';
import { sha256Hex } from '../../lib/crypto';
import { parsePlist, PData, PDate, type PDict, type PValue } from './plist';

const V = 'seb.validation';
const host = z
  .string(V)
  .trim()
  .min(1, V)
  .max(200, V)
  .regex(/^[A-Za-z0-9*.:-]+$/, V);

/** A program name as the teacher types it: `TeamViewer.exe` on Windows, a process name or a bundle id (`com.x.App`) on macOS. */
const program = z
  .string(V)
  .trim()
  .min(1, V)
  .max(100, V)
  .regex(/^[A-Za-z0-9][A-Za-z0-9 ._+-]*$/, V);

export const sebOptions = z.object({
  /** Programs SEB refuses to run alongside the exam, and closes if they are running (blacklist). */
  prohibited_processes: z.array(program, V).max(50, V).optional(),
  /** Programs that may run next to SEB; with any listed, SEB lets only these and its own through (whitelist). */
  permitted_processes: z.array(program, V).max(50, V).optional(),
  allow_quit: z.boolean(V).optional(),
  allowed_hosts: z.array(host, V).max(50, V).optional(),
  allow_spellcheck: z.boolean(V).optional(),
  allow_back_forward: z.boolean(V).optional(),
  allow_reload: z.boolean(V).optional(),
  show_taskbar: z.boolean(V).optional(),
  audio_control: z.boolean(V).optional(),
  /** Ignored: an exam is always in full screen ({@link buildConfig}). Older Apps still send it. */
  view_mode: z.enum(['window', 'fullscreen'], V).optional(),
  clear_cookies: z.boolean(V).optional(),
  use_template_as_is: z.boolean(V).optional(),
  /** Open-book exam: inside SEB the course's materials (its announcements) can be opened too (App and URL filter). */
  open_book: z.boolean(V).optional(),
  /** Allow only the pages the exam needs instead of the whole site (narrowRules). Untested on a real SEB, so opt-in. */
  narrow_url_filter: z.boolean(V).optional(),
});
export type SebOptions = z.output<typeof sebOptions>;

const isWindows = (name: string) => /\.exe$/i.test(name);
const isBundleId = (name: string) => /^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+){2,}$/.test(name) && !isWindows(name);

/** Windows names go to `executable` (os 1); macOS gets a bundle id in `identifier` or a process name in `executable` (os 0). */
function target(name: string): { executable: string; identifier: string; os: number } {
  if (isWindows(name)) return { executable: name, identifier: '', os: 1 };
  return isBundleId(name) ? { executable: '', identifier: name, os: 0 } : { executable: name, identifier: '', os: 0 };
}

const prohibitedEntry = (name: string): PDict => ({
  active: true,
  currentUser: true,
  description: name,
  strongKill: true,
  ...target(name),
});

const permittedEntry = (name: string): PDict => ({
  active: true,
  allowUserToChooseApp: false,
  allowedExecutables: '',
  arguments: [],
  autostart: false,
  description: name,
  iconInTaskbar: true,
  path: '',
  runInBackground: false,
  strongKill: false,
  title: name,
  windowHandling: 0,
  ...target(name),
});

/** The template's own list stays; names already in it are not added twice. */
function withPrograms(existing: PValue | undefined, names: string[], make: (n: string) => PDict): PValue[] {
  const list = Array.isArray(existing) ? [...existing] : [];
  const text = (v: PValue | undefined) => (typeof v === 'string' || typeof v === 'number' ? String(v) : '');
  const key = (d: PDict) => `${text(d.os)}|${text(d.identifier)}|${text(d.executable).toLowerCase()}`;
  const isDict = (e: PValue): e is PDict => typeof e === 'object' && !Array.isArray(e) && !(e instanceof PDate) && !(e instanceof PData);
  const have = new Set(list.filter(isDict).map(key));
  for (const n of names) {
    const entry = make(n);
    if (!have.has(key(entry))) list.push(entry);
  }
  return list;
}

export interface ConfigInput {
  templateXml: string | null;
  options: SebOptions;
  quitHash: string | null;
  /** This site's origin: the exam page, the quit page and the first allowed host. */
  origin: string;
  courseId: string;
  activityId: string;
  /** A one-time sign-in code for the start URL (login.ts): this file is then one student's own. */
  loginCode?: string | null;
}

/** The exam's own full-screen page in the App (Routes.exam). */
export const startUrlOf = (origin: string, courseId: string, activityId: string) => `${origin}/courses/${courseId}/exam/${activityId}`;
/** The exam page with the one-time sign-in code, when there is one. */
export const withLogin = (url: string, code: string | null) => (code === null ? url : `${url}?exam_login=${encodeURIComponent(code)}`);
export const quitUrlOf = (origin: string) => `${origin}/seb/quit`;

/**
 * The narrowed URL filter (SEB's non-regex rules: a path is matched whole, `*` matches anything, a rule without a query
 * takes any query, and an empty path or `/` matches every path, so none is written). With the content filter off, as
 * the generated file has it, SEB filters page loads only (the start page, a reload, a typed or followed link, the
 * sign-in redirects and opened files), not what a page fetches; the App's own routing keeps it on the exam between
 * page loads (docs/05-seb-api.md §5).
 */
function narrowRules(i: ConfigInput): string[] {
  const o = i.origin;
  const course = `${o}/courses/${i.courseId}`;
  return [
    startUrlOf(o, i.courseId, i.activityId),
    `${o}/login`,
    `${o}/consent`,
    // The App's exam-only session pages (signed in, exam over, short code): SEB may reload any of them.
    `${o}/exam-session`,
    `${o}/exam-ended`,
    `${o}/exam-code`,
    quitUrlOf(o),
    // Sign-in (password, school SSO callbacks), the exam's own calls and file downloads all live under the API.
    `${o}/api/v1/*`,
    // The App's shell, in case a SEB version filters what a page loads as well.
    `${o}/main.dart*`,
    `${o}/flutter*`,
    `${o}/assets/*`,
    `${o}/canvaskit/*`,
    `${o}/icons/*`,
    `${o}/manifest.json`,
    `${o}/favicon.png`,
    `${o}/version.json`,
    `${o}/splash.js`,
    ...(i.options.open_book === true ? [`${course}/announcements`, `${course}/announcements/*`] : []),
  ];
}

export function buildConfig(i: ConfigInput): PDict {
  const base: PDict = i.templateXml === null ? { originatorVersion: 'UniCou' } : parsePlist(i.templateXml);
  if (i.options.use_template_as_is === true && i.templateXml !== null) return base;
  // The site itself is written with its scheme; extra hosts are plain host expressions (any scheme, any path).
  const site = i.options.narrow_url_filter === true ? narrowRules(i) : [`${i.origin}/*`];
  const rules: PValue[] = [...site, ...(i.options.allowed_hosts ?? [])].map((expression) => ({
    action: 1,
    active: true,
    expression,
    expressionIsRegex: false,
  }));
  const o = i.options;
  const out: PDict = {
    ...base,
    startURL: withLogin(startUrlOf(i.origin, i.courseId, i.activityId), i.loginCode ?? null),
    quitURL: quitUrlOf(i.origin),
    sendBrowserExamKey: true,
    URLFilterEnable: true,
    URLFilterEnableContentFilter: false,
    urlFilterRules: rules,
    examSessionClearCookiesOnStart: o.clear_cookies ?? true,
    // Full screen, whatever the template says: SEB's own default is a window, which can be minimised and made smaller.
    browserViewMode: 1,
  };
  if (o.allow_quit !== undefined) out.allowQuit = o.allow_quit;
  if (o.allow_spellcheck !== undefined) out.allowSpellCheck = o.allow_spellcheck;
  if (o.allow_back_forward !== undefined) out.allowBrowsingBackForward = o.allow_back_forward;
  if (o.allow_reload !== undefined) {
    out.browserWindowAllowReload = o.allow_reload;
    out.showReloadButton = o.allow_reload;
  }
  if (o.show_taskbar !== undefined) out.showTaskBar = o.show_taskbar;
  if (o.audio_control !== undefined) out.enableAudioControl = o.audio_control;
  if (o.prohibited_processes !== undefined && o.prohibited_processes.length > 0)
    out.prohibitedProcesses = withPrograms(base.prohibitedProcesses, o.prohibited_processes, prohibitedEntry);
  if (o.permitted_processes !== undefined && o.permitted_processes.length > 0)
    out.permittedProcesses = withPrograms(base.permittedProcesses, o.permitted_processes, permittedEntry);
  if (i.quitHash !== null) out.hashedQuitPassword = i.quitHash;
  return out;
}

/** SEB stores the quit password as the lowercase hex SHA-256 of the password. */
export const hashQuitPassword = (password: string) => sha256Hex(password);

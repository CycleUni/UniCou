import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { Access, SchoolPermission } from '../src/lib/access';
import layout from '../src/layouts/Layout.astro?raw';

const answers: Record<string, unknown> = {};
const asked: string[] = [];
const signOut = vi.fn(async () => undefined);
vi.mock('../src/lib/signOut', () => ({ signOut, finishOwedSignOut: async () => false, watchSignOutElsewhere: () => undefined }));
vi.mock('../src/lib/accountCenter', () => ({ accountCenterUrl: async () => (answers['center'] as string | undefined) ?? '' }));

const { ApiError } = await import('../src/lib/api');
const { forgetAll } = await import('../src/lib/api');
const { bootstrap, showCounts } = await import('../src/lib/shell');

/** The menu as Layout.astro has it: the pages it lists, hidden until bootstrap() says otherwise. */
const MENU = ['', ...[...layout.matchAll(/href: `\$\{base\}\/([\w/-]+)\/`/g)].map((m) => m[1]!)];
const menuHtml = `
  <header><div id="school-box" hidden></div><a id="who" href="/account/" hidden></a></header>
  <nav class="main-nav">
    <button type="button" class="nav-toggle" aria-expanded="false"><span class="count" data-count="total-pending" hidden></span></button>
    <div class="nav-panel">
      <a data-nav hidden href="/">home</a>
      <div class="nav-group">${MENU.slice(1)
        .map((p) => `<a data-nav hidden href="/${p}/">${p}<span class="count" data-count="${p === 'reports' ? 'open-reports' : p === 'teachers' ? 'pending-teachers' : ''}" hidden></span></a>`)
        .join('</div><div class="nav-group">')}</div>
      <div class="nav-group"><a data-staff hidden>staff</a></div>
    </div>
  </nav>
  <main><h1>T</h1></main>`;

const JOBS: Record<'owner' | 'it' | 'academic', SchoolPermission[]> = {
  owner: ['unicou.school.view', 'unicou.school.sources', 'unicou.school.import', 'unicou.school.teaching', 'unicou.school.audit'],
  it: ['unicou.school.view', 'unicou.school.sources', 'unicou.school.import', 'unicou.school.audit'],
  academic: ['unicou.school.view', 'unicou.school.import', 'unicou.school.teaching'],
};
const school = (id: string, job: keyof typeof JOBS) => ({ id, name: `School ${id}`, uniauth_id: `TW-${id}`, permissions: JOBS[job] });
const PLATFORM: Access = { platform: true, super: false, schools: [] };
const SUPER: Access = { platform: true, super: true, schools: [] };
const of = (...schools: Access['schools']): Access => ({ platform: false, super: false, schools });

function at(url: string) {
  const u = new URL(url, 'http://localhost');
  history.replaceState(null, '', u.pathname + u.search);
}

beforeEach(() => {
  sessionStorage.clear();
  document.body.innerHTML = menuHtml;
  delete document.body.dataset.state;
  at('/');
  asked.length = 0;
  signOut.mockClear();
  for (const k of Object.keys(answers)) delete answers[k];
  answers['/me'] = { id: 'a', role: 'teacher', admin_scope: 'platform', display_name: 'A' };
  answers['/admin/schools'] = { results: [{ id: 's1', name: 'One', registry: { id: 'TW-s1' } }] };
  answers['/admin/overview'] = { pending_teachers: 2, open_reports: 3 };
  vi.stubGlobal('fetch', async (input: string) => {
    const path = input.replace('/api/v1', '');
    asked.push(path);
    const answer = answers[path.split('?')[0]!];
    if (answer instanceof ApiError) return Response.json({ error: { code: answer.code } }, { status: answer.status });
    return Response.json(answer ?? {});
  });
});

/** Runs bootstrap(); resolves to its session, or null when the page was not to go on. */
async function open(access: Access | InstanceType<typeof ApiError>, url = '/') {
  at(url);
  forgetAll(); // the minute's cache of the load before
  answers['/admin/me'] = access;
  const done = bootstrap().then((s) => s);
  const session = await Promise.race([done, new Promise<null>((r) => setTimeout(() => r(null), 30))]);
  return session;
}
const menu = () => [...document.querySelectorAll<HTMLAnchorElement>('a[data-nav]')].filter((a) => !a.hidden).map((a) => a.pathname.replace(/^\/|\/$/g, ''));
const picker = () => document.querySelector<HTMLSelectElement>('#school-pick');
const line = () => document.querySelector('main p')?.textContent;

describe('bootstrap(): the first request of a page', () => {
  it.each([
    [0, 'common.errUnavailable'],
    [503, 'common.errUnavailable'],
    [403, 'auth.errAccountDisabled'],
    [429, 'common.errThrottled'],
  ])('shows an error state instead of a blank page for ApiError %i', async (status, code) => {
    vi.stubGlobal('location', { pathname: '/', search: '', assign: vi.fn() });
    vi.stubGlobal('fetch', async () => (status === 0 ? Promise.reject(new TypeError('offline')) : Response.json({ error: { code } }, { status })));
    await expect(bootstrap()).rejects.toBeInstanceOf(ApiError);
    expect(document.body.dataset.state).toBe('offline');
    expect(document.querySelector('.offline')).not.toBeNull();
    expect(signOut).not.toHaveBeenCalled();
    vi.unstubAllGlobals();
  });

  it('UniAuth not answering is the offline state, not "no access"', async () => {
    at('/');
    answers['/admin/me'] = new ApiError(503, 'common.errUnavailable');
    await expect(bootstrap()).rejects.toBeInstanceOf(ApiError);
    expect(document.body.dataset.state).toBe('offline');
    expect(signOut).not.toHaveBeenCalled();
  });
});

describe('the gate is GET /admin/me', () => {
  it('lets in a teacher with a school role', async () => {
    const session = await open(of(school('s1', 'academic')));
    expect(session?.school).toBe('s1');
    expect(signOut).not.toHaveBeenCalled();
  });

  it.each(['common.errForbidden', 'admin.errNoSchool'])('turns away on %s, whatever the account role says', async (code) => {
    answers['/me'] = { id: 'a', role: 'admin', admin_scope: 'school', display_name: 'A' };
    expect(await open(new ApiError(403, code))).toBeNull();
    expect(signOut).toHaveBeenCalled();
  });

  it('lets the account page run while a second factor still has to be added', async () => {
    const session = await open(new ApiError(403, 'auth.errSecondFactorEnrolRequired'), '/account/');
    expect(session?.me.id).toBe('a');
  });
});

describe('the menu', () => {
  const SCHOOL_PAGES = ['', 'courses', 'stats', 'alerts', 'settings/periods', 'settings/school-integration', 'review-pack'];
  const sorted = (xs: string[]) => [...xs].sort();

  it('lists every page of the console it should', () => {
    expect(sorted(MENU)).toEqual(
      sorted(['', 'teachers', 'reports', 'users', 'courses', 'schools', 'stats', 'alerts', 'settings/periods', 'settings/school-integration', 'site-notice', 'audit', 'review-pack']),
    );
  });

  it.each([
    ['a platform admin', PLATFORM, sorted(MENU)],
    ['a super admin', SUPER, sorted(MENU)],
    ['an owner', of(school('s1', 'owner')), sorted([...SCHOOL_PAGES, 'teachers', 'users', 'audit'])],
    ['IT', of(school('s1', 'it')), sorted([...SCHOOL_PAGES, 'audit'])],
    ['academic affairs', of(school('s1', 'academic')), sorted([...SCHOOL_PAGES, 'teachers', 'users'])],
  ])('for %s', async (_, access, pages) => {
    await open(access);
    expect(sorted(menu())).toEqual(pages);
    for (const group of document.querySelectorAll<HTMLElement>('.nav-group')) {
      expect(group.hidden).toBe(![...group.querySelectorAll('a')].some((a) => !a.hidden));
    }
  });

  it('follows the school chosen for somebody with different jobs', async () => {
    const access = of(school('s1', 'it'), school('s2', 'academic'));
    await open(access, '/?school_id=s2');
    expect(menu()).toContain('users');
    expect(menu()).not.toContain('audit');
    document.body.innerHTML = menuHtml;
    await open(access, '/?school_id=s1');
    expect(menu()).toContain('audit');
    expect(menu()).not.toContain('users');
  });

  it.each([
    ['an owner', 'owner', true],
    ['academic affairs', 'academic', false],
  ] as const)("links %s to UniAuth's page of the school: %s", async (_, job, shown) => {
    answers['center'] = 'https://account.example/account/';
    await open(of(school('s1', job)));
    await new Promise((r) => setTimeout(r));
    const link = document.querySelector<HTMLAnchorElement>('a[data-staff]')!;
    expect(!link.hidden).toBe(shown);
    if (shown) expect(link.href).toBe('https://account.example/account/admin/school-staff?school=TW-s1');
  });

  it('has no such link with accounts of its own', async () => {
    await open(of(school('s1', 'owner')));
    expect(document.querySelector<HTMLAnchorElement>('a[data-staff]')!.hidden).toBe(true);
  });
});

describe('the school of the page', () => {
  const two = of(school('s1', 'owner'), school('s2', 'academic'));

  it('is put in the address and the links, and sent with every admin call that takes it', async () => {
    const session = await open(two);
    expect(session?.school).toBe('s1');
    expect(location.search).toBe('?school_id=s1');
    expect(picker()!.value).toBe('s1');
    expect([...picker()!.options].map((o) => o.value)).toEqual(['s1', 's2']);
    expect(document.querySelector('a[data-nav][href^="/users/"]')!.getAttribute('href')).toBe('/users/?school_id=s1');
    expect(document.querySelector('#who')!.getAttribute('href')).toBe('/account/?school_id=s1');
    expect(asked).toContain('/admin/overview?school_id=s1');
    expect(asked).not.toContain('/admin/schools');
  });

  it('is the last one used in this tab when the address names none', async () => {
    await open(two, '/?school_id=s2');
    document.body.innerHTML = menuHtml;
    expect((await open(two, '/courses/'))?.school).toBe('s2');
  });

  it('falls back to one of theirs for an address of a school that is not', async () => {
    const session = await open(of(school('s1', 'owner')), '/courses/?school_id=gone');
    expect(session?.school).toBe('s1');
    expect(location.search).toBe('?school_id=s1');
    expect(picker()).toBeNull();
    expect(document.querySelector('.school-name')!.textContent).toBe('School s1');
    // Asked afresh before giving up on the address.
    expect(asked.filter((p) => p === '/admin/me')).toHaveLength(2);
  });

  it('is all of them, or the chosen one, for a platform admin', async () => {
    expect((await open(PLATFORM, '/users/'))?.school).toBeNull();
    expect([...picker()!.options].map((o) => o.textContent)).toEqual(['所有學校', 'One']);
    document.body.innerHTML = menuHtml;
    expect((await open(PLATFORM, '/users/?school_id=s1'))?.school).toBe('s1');
    expect(picker()!.value).toBe('s1');
  });

  it('has to be chosen where a page needs one, except for the platform default', async () => {
    expect(await open(PLATFORM, '/settings/school-integration/')).toBeNull();
    expect(line()).toBe('請選擇學校');
    document.body.innerHTML = menuHtml;
    expect(await open(PLATFORM, '/settings/periods/')).toBeNull();
    document.body.innerHTML = menuHtml;
    expect((await open(SUPER, '/settings/periods/'))?.school).toBeNull();
    expect(picker()!.options[0]!.textContent).toBe('平台預設');
  });

  it('has no picker on a platform page, which keeps the choice in its links', async () => {
    await open(PLATFORM, '/reports/?school_id=s1');
    expect(document.getElementById('school-box')!.hidden).toBe(true);
    expect(document.querySelector('a[data-nav][href^="/users/"]')!.getAttribute('href')).toBe('/users/?school_id=s1');
    expect(asked).toContain('/admin/overview');
  });
});

describe('a page opened without the right', () => {
  it.each([
    ['/users/', of(school('s1', 'it'))],
    ['/audit/', of(school('s1', 'academic'))],
    ['/schools/', of(school('s1', 'owner'))],
    ['/site-notice/', of(school('s1', 'owner'))],
  ])('%s shows one line and does not run', async (url, access) => {
    expect(await open(access, url)).toBeNull();
    expect(line()).toBe('你沒有權限執行此操作。');
    expect(document.querySelector('#toasts')).toBeNull();
  });
});

describe('the counts in the menu', () => {
  const count = (key: string) => document.querySelector<HTMLElement>(`[data-count="${key}"]`)!;

  it('open reports come with the overview: one request for both counts', async () => {
    answers['/admin/overview'] = { pending_teachers: 0, open_reports: 120 };
    await open(PLATFORM, '/courses/');
    await vi.waitFor(() => expect(count('open-reports').textContent).toBe('99+'));
    expect(asked.filter((p) => p.startsWith('/admin/overview'))).toHaveLength(1);
  });

  it('the dashboard reads the overview itself: not asked twice, and its counts reach the menu', async () => {
    at('/');
    answers['/admin/me'] = PLATFORM;
    await bootstrap({ counts: false });
    expect(asked.some((p) => p.startsWith('/admin/overview'))).toBe(false);
    showCounts({ pending_teachers: 0, open_reports: 3 } as Parameters<typeof showCounts>[0]);
    expect(count('open-reports').textContent).toBe('3');
  });

  it('leaves out the applications of a school the person does not review', async () => {
    answers['/admin/overview'] = { pending_teachers: 2, open_reports: null };
    await open(of(school('s1', 'it')), '/courses/');
    expect(count('total-pending').hidden).toBe(true);
  });

  it('toggles the mobile menu with Escape', async () => {
    await open(PLATFORM);
    const toggle = document.querySelector<HTMLButtonElement>('.nav-toggle')!;
    toggle.click();
    expect(toggle.getAttribute('aria-expanded')).toBe('true');
    document.querySelector('nav')!.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    expect(toggle.getAttribute('aria-expanded')).toBe('false');
  });
});

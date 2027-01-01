import { beforeEach, describe, expect, it, vi } from 'vitest';
import { importAlert } from '../src/lib/importAlert';
import { badRow, importScreen } from '../src/lib/importScreen';
import { heldReason, numbers, problemsCsv, type Run, type RunDetail, runPage, runRows } from '../src/lib/importRuns';
import { poll, POLL_MAX, POLL_MIN } from '../src/lib/poll';
import { tabs } from '../src/lib/tabs';
import { termDialog, termRows } from '../src/lib/terms';

beforeEach(() => {
  document.body.innerHTML = '';
  HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
    this.setAttribute('open', '');
  };
  HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
    this.removeAttribute('open');
  };
});

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status });
/** Answers by method and path; records what was sent. */
function server(answer: (call: string, body: unknown) => Response | Promise<Response>) {
  const calls: { call: string; body: unknown }[] = [];
  vi.stubGlobal(
    'fetch',
    vi.fn(async (url: string, init?: RequestInit) => {
      const call = `${init?.method ?? 'GET'} ${String(url).replace(/^.*\/admin/, '')}`;
      const body = typeof init?.body === 'string' ? (JSON.parse(init.body) as unknown) : undefined;
      calls.push({ call, body });
      return answer(call, body);
    }),
  );
  return calls;
}

const run = (over: Partial<RunDetail> = {}): RunDetail => ({
  id: 'r1',
  term: '1151',
  file_name: 'a.csv',
  status: 'ready',
  held: [],
  counts: { rows: 3, new: 1, added: 2, removed: 4, errors: 0, missing: 0 },
  error: null,
  created_at: 1,
  progress: { done: 0, total: 1 },
  courses: [{ code: 'CS/1', title: '<b>甲</b>', state: 'changed', added: 2, removed: 4, imported: 9, row_errors: 0, errors: [], over_share: false, result: null, result_added: null, result_removed: null, result_errors: null }],
  next_cursor: null,
  ...over,
});

const settle = () => new Promise((r) => setTimeout(r, 0));
const button = (text: string, root: ParentNode = document) =>
  [...root.querySelectorAll('button')].find((b) => b.textContent === text) as HTMLButtonElement;
/** Every control has a name a screen reader can say. */
function named(root: ParentNode): string[] {
  return [...root.querySelectorAll<HTMLElement>('input, select, button, progress, table')]
    .filter((el) => {
      if (el.getAttribute('aria-label') || el.closest('label')) return false;
      if (el.tagName === 'TABLE') return el.querySelector('caption') === null;
      return el.textContent?.trim() === '';
    })
    .map((el) => el.outerHTML);
}

async function chosen(screen: ReturnType<typeof importScreen>, root: HTMLElement, text: string) {
  const input = root.querySelector<HTMLInputElement>('input[type=file]')!;
  const file = new File([text], 'a.csv');
  // jsdom's File cannot be read as bytes.
  file.arrayBuffer = async () => new TextEncoder().encode(text).buffer as ArrayBuffer;
  Object.defineProperty(input, 'files', { value: [file], configurable: true });
  await screen.read(0);
}

const GOOD = '課號,課名,身分,Email\nCS1,甲,教師,t@x.tw\nCS1,甲,學生,a@x.tw\nCS1,甲,學生,b@x.tw\nCS1,甲,學生,d@x.tw\n';
const terms = [{ code: '1151', name: '上', current: true }];

describe('the import screen', () => {
  function start(answer: Parameters<typeof server>[0] = () => json({})) {
    const calls = server(answer);
    const root = document.body.appendChild(document.createElement('div'));
    const go = vi.fn();
    const screen = importScreen(root, { school: 's1', terms, close: vi.fn(), go, waits: { sleep: async () => undefined, online: async () => undefined } });
    const submit = root.querySelector<HTMLButtonElement>('button[type=submit]')!;
    return { calls, root, go, screen, submit };
  }

  it('prefills the current term and shows the matched columns beside the first three rows', async () => {
    const { root, screen, submit } = start();
    expect(root.querySelector<HTMLInputElement>('input[list]')!.value).toBe('1151');
    expect(submit.disabled).toBe(true);
    await chosen(screen, root, GOOD);
    expect([...root.querySelectorAll('.columns tbody tr')].map((tr) => tr.querySelector('select')!.value)).toEqual(['課號', '課名', '身分', 'Email', '', '']);
    const email = root.querySelectorAll('.columns tbody tr')[3]!;
    expect([...email.querySelectorAll('td')].slice(1).map((td) => td.textContent)).toEqual(['t@x.tw', 'a@x.tw', 'b@x.tw']);
    expect(submit.disabled).toBe(false);
    expect(named(root)).toEqual([]);
  });

  it('stops the button while a required field has no column or there is nothing to send, and says which', async () => {
    const { root, screen, submit } = start();
    await chosen(screen, root, '課號,課名,姓名\nCS1,甲,王\n');
    expect(submit.disabled).toBe(true);
    expect(root.textContent).toContain('缺少欄位：身分、Email');
    await chosen(screen, root, '課號,課名,身分,Email\n');
    expect(submit.disabled).toBe(true);
    expect(root.textContent).toContain('檔案沒有任何資料列。');
    await chosen(screen, root, '課號,課名,身分,Email\nCS1,甲,家長,p@x.tw\nCS1,甲,學生,a@x.tw\n');
    expect(submit.disabled).toBe(false);
    expect(root.textContent).toContain(badRow({ line: 2, field: 'role', code: 'unknown_value' }));
  });

  it('uploads the rows, asks for the check and goes to the run’s page', async () => {
    const { calls, root, go, screen, submit } = start((call) => json({ id: 'r9' }, call === 'POST /schools/s1/imports' ? 201 : 200));
    await chosen(screen, root, GOOD);
    submit.click();
    await vi.waitFor(() => expect(go).toHaveBeenCalled());
    expect(calls.map((c) => c.call)).toEqual(['POST /schools/s1/imports', 'PUT /schools/s1/imports/r9/rows', 'POST /schools/s1/imports/r9/check']);
    expect(calls[0]!.body).toEqual({ term: '1151', file_name: 'a.csv', rows: 4 });
    expect(go.mock.calls[0]![0]).toContain('/settings/school-integration/detail/?id=r9&school_id=s1');
  });

  it('goes on with the same run after a failure, and links the run that is in the way', async () => {
    let refuse = true;
    const { calls, root, go, screen, submit } = start((call) => {
      if (call.startsWith('PUT') && refuse) return json({ error: { code: 'common.errValidation' } }, 400);
      return json({ id: 'r9' });
    });
    await chosen(screen, root, GOOD);
    submit.click();
    await vi.waitFor(() => expect(submit.textContent).toBe('繼續上傳'));
    refuse = false;
    submit.click();
    await vi.waitFor(() => expect(go).toHaveBeenCalled());
    expect(calls.filter((c) => c.call === 'POST /schools/s1/imports')).toHaveLength(1);

    document.body.innerHTML = '';
    const other = start(() => json({ error: { code: 'admin.errImportRunExists', run_id: 'old' } }, 409));
    await chosen(other.screen, other.root, GOOD);
    other.submit.click();
    await vi.waitFor(() => expect(other.root.querySelector('a')?.getAttribute('href')).toContain('id=old'));
    expect(other.go).not.toHaveBeenCalled();
  });

  it('warns that leaving stops the upload only while rows are going', async () => {
    let answer = () => undefined as void;
    const { root, go, screen, submit } = start(async (call) => {
      if (call.startsWith('PUT')) await new Promise<void>((r) => (answer = r));
      return json({ id: 'r9' });
    });
    const leaving = () => {
      const e = new Event('beforeunload', { cancelable: true });
      dispatchEvent(e);
      return e.defaultPrevented;
    };
    await chosen(screen, root, GOOD);
    submit.click();
    await vi.waitFor(() => expect(root.textContent).toContain('關閉此頁面會中止上傳'));
    expect(leaving()).toBe(true);
    expect(root.querySelector<HTMLInputElement>('input[type=file]')!.disabled).toBe(true);
    answer();
    await vi.waitFor(() => expect(go).toHaveBeenCalled());
    expect(leaving()).toBe(false);
  });
});

describe('a run’s page', () => {
  async function open(first: RunDetail, answer: (call: string) => Response | undefined = () => undefined) {
    let now = first;
    const calls = server((call) => answer(call) ?? json(call === 'GET /schools/s1/imports/r1' ? now : {}));
    const root = document.body.appendChild(document.createElement('div'));
    const page = runPage(root, 's1', 'r1');
    await page.load();
    return { calls, root, page, set: (next: RunDetail) => (now = next) };
  }

  it('shows four numbers, applies after a question and loads a course’s people when opened', async () => {
    const { calls, root, page, set } = await open(run(), (call) =>
      call.includes('/courses/') ? json({ people: [{ action: 'remove', role: 'student', email: 'z@x.tw', name: null, student_no: '01', error: null }], next_cursor: null }) : undefined,
    );
    expect([...root.querySelectorAll('.stat')].map((s) => s.textContent)).toEqual(['1新課程', '2加入', '4移出', '0問題']);
    expect(root.querySelector('summary b')).toBeNull();
    const details = root.querySelector('details')!;
    details.open = true;
    details.dispatchEvent(new Event('toggle'));
    await vi.waitFor(() => expect(root.textContent).toContain('z@x.tw'));
    expect(calls.map((c) => c.call)).toContain('GET /schools/s1/imports/r1/courses/CS%2F1');
    expect(named(root)).toEqual([]);

    button('套用', root).click();
    const dlg = document.querySelector('dialog')!;
    expect(dlg.textContent).toContain('加入 2、移出 4');
    set(run({ status: 'done' }));
    button('套用', dlg).click();
    await vi.waitFor(() => expect(button('套用', root)).toBeUndefined());
    expect(calls.find((c) => c.call === 'POST /schools/s1/imports/r1/apply')!.body).toEqual({ accept_held: false });
    expect(button('取消匯入', root)).toBeUndefined();
    page.stop();
  });

  it('says why a run is held and applies it only once that is ticked', async () => {
    const { calls, root, page } = await open(run({ status: 'held', held: ['missing_courses', 'school_share'], counts: { missing: 2 } }));
    expect(root.textContent).toContain('本學期有 2 門課不在檔案中。');
    expect(root.textContent).toContain(heldReason('school_share', {}));
    expect(button('套用', root).disabled).toBe(true);
    const box = root.querySelector<HTMLInputElement>('input[type=checkbox]')!;
    box.click();
    expect(button('套用', root).disabled).toBe(false);
    button('套用', root).click();
    button('套用', document.querySelector('dialog')!).click();
    await vi.waitFor(() => expect(calls.find((c) => c.call.endsWith('/apply'))?.body).toEqual({ accept_held: true }));
    page.stop();
  });

  it('cancels after a question, and shows what is true when somebody else was first', async () => {
    const { calls, root, page, set } = await open(run(), (call) =>
      call.endsWith('/cancel') ? json({ error: { code: 'admin.errImportState' } }, 409) : undefined,
    );
    button('取消匯入', root).click();
    set(run({ status: 'applying', progress: { done: 1, total: 3 } }));
    button('取消匯入', document.querySelector('dialog')!).click();
    await vi.waitFor(() => expect(root.querySelector('progress')?.getAttribute('value')).toBe('1'));
    expect(root.textContent).toContain('已處理 1／3 門課');
    expect(root.textContent).toContain('可以關閉此頁面。');
    expect(calls.filter((c) => c.call.endsWith('/cancel'))).toHaveLength(1);
    expect(button('套用', root)).toBeUndefined();
    page.stop();
  });

  it('has a text for failure, waiting upload and a run that is not there', async () => {
    const failed = await open(run({ status: 'failed', error: 'common.errInternal', counts: null }));
    expect(failed.root.textContent).toContain('伺服器發生錯誤。');
    document.body.innerHTML = '';
    const collecting = await open(run({ status: 'collecting', counts: null, courses: [] }));
    expect(collecting.root.textContent).toContain('檔案尚未完整上傳。');
    expect(button('取消匯入', collecting.root)).toBeDefined();
    collecting.page.stop();
    document.body.innerHTML = '';
    const gone = await open(run(), () => json({ error: { code: 'common.errNotFound' } }, 404));
    expect(gone.root.querySelector('[role=alert]:not([hidden])')).not.toBeNull();
    expect(button('重試', gone.root)).toBeUndefined();
  });

  it('counts what was applied once it is done', () => {
    const counts = { new: 1, added: 9, removed: 9, errors: 5, applied_added: 7, applied_removed: 6, applied_errors: 2, refused: 1, missing: 1 };
    expect(numbers(run({ status: 'done', counts })).map((n) => n[1])).toEqual([1, 7, 6, 4]);
    expect(numbers(run({ counts })).map((n) => n[1])).toEqual([1, 9, 9, 6]);
  });

  it('exports every page of problems, and no cell a spreadsheet would run', async () => {
    server((call) => {
      if (call.includes('part=courses')) return json({ problems: [{ course_code: '=1+1', role: null, email: null, name: null, student_no: null, errors: ['missing'] }], next_cursor: null });
      const second = call.includes('cursor=5');
      return json({ problems: [{ course_code: 'C', role: 'student', email: second ? 'two@x.tw' : 'one@x.tw', name: '@n', student_no: '01', errors: ['common.errInternal'] }], next_cursor: second ? null : 5 });
    });
    const text = await problemsCsv('/admin/schools/s1/imports/r1');
    expect(text.startsWith('\uFEFF')).toBe(true);
    expect(text).toContain("'=1+1");
    expect(text).toContain("'@n");
    expect(text).toContain('one@x.tw');
    expect(text).toContain('two@x.tw');
  });
});

describe('the list, the terms, the tabs and the overview’s line', () => {
  it('lists runs and what was synced before them, newest first, linking the runs', () => {
    const list: Run[] = [
      run({ created_at: 5, status: 'done', counts: { applied_courses: 2, applied_added: 3, applied_removed: 1, applied_errors: 0, refused: 1, missing: 1 } }),
    ];
    const rows = runRows('s1', list, [{ source: 'upload', term: '1142', status: 'failed', summary: { error: 'common.errInternal' }, created_at: 9 }]);
    expect(rows.map((r) => r.querySelector('td')!.nextElementSibling!.textContent)).toEqual(['上傳', 'a.csv']);
    expect(rows[1]!.querySelector('a')!.getAttribute('href')).toContain('detail/?id=r1&school_id=s1');
    expect(rows[1]!.textContent).toContain('2 門課，加入 3、移出 1，2 個問題');
  });

  it('marks the current term and keeps the dialog open with what the API refused', async () => {
    const term = { code: '1151', name: '上', first_day: '2026-09-01', last_day: '2027-01-15', current: true };
    expect(termRows([term], vi.fn())[0]!.textContent).toContain('目前');
    let refuse = true;
    const calls = server(() => (refuse ? json({ error: { code: 'admin.errTermOverlap' } }, 409) : json({ results: [term] })));
    const saved = termDialog('s1', term);
    const dlg = document.querySelector('dialog')!;
    expect(named(dlg)).toEqual([]);
    button('儲存', dlg).click();
    await vi.waitFor(() => expect(dlg.textContent).toContain('日期與另一個學期重疊。'));
    refuse = false;
    button('儲存', dlg).click();
    expect(await saved).toEqual([term]);
    expect(calls.at(-1)).toEqual({ call: 'PUT /schools/s1/terms/1151', body: { code: '1151', name: '上', first_day: '2026-09-01', last_day: '2027-01-15' } });
  });

  it('switches tabs by click and arrow keys, skipping one that is not offered', () => {
    document.body.innerHTML =
      '<div role="tablist">' +
      ['a', 'b', 'c'].map((n) => `<button role="tab" data-tab="${n}" aria-controls="p-${n}">${n}</button>`).join('') +
      '</div><div id="p-a"></div><div id="p-b"></div><div id="p-c"></div>';
    const list = document.querySelector<HTMLElement>('[role=tablist]')!;
    list.querySelectorAll<HTMLButtonElement>('button')[1]!.hidden = true;
    tabs(list);
    const shown = () => ['a', 'b', 'c'].filter((n) => !document.getElementById(`p-${n}`)!.hidden);
    expect(shown()).toEqual(['a']);
    list.querySelector('button')!.focus();
    list.querySelector('button')!.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true }));
    expect(shown()).toEqual(['c']);
    expect(document.activeElement!.textContent).toBe('c');
    expect(location.search).toContain('tab=c');
    list.querySelector('button')!.click();
    expect(shown()).toEqual(['a']);
  });

  it('links the held or failed run', () => {
    const alert = importAlert('s1', { id: 'r1', status: 'failed' });
    expect(alert.textContent).toContain('校務資料匯入失敗。');
    expect(alert.querySelector('a')!.getAttribute('href')).toContain('id=r1');
  });
});

describe('poll', () => {
  it('reads less often while nothing moves, not while hidden, and stops when told there is nothing to wait for', async () => {
    vi.useFakeTimers();
    let hidden = false;
    vi.spyOn(document, 'hidden', 'get').mockImplementation(() => hidden);
    let mark: string | null = 'a';
    const read = vi.fn(async () => mark);
    const p = poll(read);
    await vi.advanceTimersByTimeAsync(POLL_MIN);
    expect(read).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(POLL_MIN);
    expect(read).toHaveBeenCalledTimes(2);
    await vi.advanceTimersByTimeAsync(POLL_MIN);
    expect(read).toHaveBeenCalledTimes(2);
    await vi.advanceTimersByTimeAsync(POLL_MAX * 4);
    const some = read.mock.calls.length;
    hidden = true;
    document.dispatchEvent(new Event('visibilitychange'));
    await vi.advanceTimersByTimeAsync(POLL_MAX * 4);
    expect(read).toHaveBeenCalledTimes(some);
    hidden = false;
    mark = null;
    document.dispatchEvent(new Event('visibilitychange'));
    await vi.advanceTimersByTimeAsync(POLL_MAX * 4);
    expect(read).toHaveBeenCalledTimes(some + 1);
    p.stop();
    vi.useRealTimers();
    await settle();
  });
});

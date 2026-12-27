import { describe, expect, it, vi } from 'vitest';
import { schoolView } from '../src/lib/perSchool';

/** A view whose reads are answered by hand, in any order. */
function setup() {
  const pending = new Map<string, { resolve: (v: string) => void; reject: (e: Error) => void }>();
  const state = { rows: '', ready: false, failed: '' };
  const view = schoolView<string>({
    read: (id) => new Promise((resolve, reject) => pending.set(id, { resolve, reject })),
    blank: () => {
      state.rows = '';
      state.failed = '';
    },
    show: (data) => (state.rows = data),
    failed: (e) => (state.failed = (e as Error).message),
    enable: (on) => (state.ready = on),
  });
  return { view, pending, state };
}

describe('schoolView', () => {
  it('is empty and disabled while loading and after a failed load, and writes nothing then', async () => {
    const { view, pending, state } = setup();
    const first = view.load('a');
    pending.get('a')!.resolve('A rows');
    await first;
    expect(state).toMatchObject({ rows: 'A rows', ready: true });

    const second = view.load('b');
    expect(state).toMatchObject({ rows: '', ready: false });
    const send = vi.fn(async () => 'x');
    expect(await view.write(send)).toBe(false);
    pending.get('b')!.reject(new Error('down'));
    await second;
    expect(state).toEqual({ rows: '', ready: false, failed: 'down' });
    expect(await view.write(send)).toBe(false);
    expect(send).not.toHaveBeenCalled();
  });

  it('ignores answers and failures of a school no longer selected', async () => {
    const { view, pending, state } = setup();
    const a = view.load('a');
    const b = view.load('b');
    pending.get('b')!.resolve('B rows');
    await b;
    pending.get('a')!.resolve('A rows');
    await a;
    expect(state).toEqual({ rows: 'B rows', ready: true, failed: '' });
    const c = view.load('c');
    const d = view.load('d');
    pending.get('d')!.resolve('D rows');
    pending.get('c')!.reject(new Error('late'));
    await Promise.all([c, d]);
    expect(state).toEqual({ rows: 'D rows', ready: true, failed: '' });
  });

  it('writes to the school whose data is shown, and keeps a late answer off another one', async () => {
    const { view, pending, state } = setup();
    const a = view.load('');
    pending.get('')!.resolve('default rows');
    await a;
    let finish: (v: string) => void = () => {};
    const send = vi.fn((_id: string) => new Promise<string>((r) => (finish = r)));
    const saving = view.write(send);
    expect(send).toHaveBeenCalledWith('');
    const b = view.load('b');
    pending.get('b')!.resolve('B rows');
    await b;
    finish('saved default rows');
    expect(await saving).toBe(true);
    expect(state.rows).toBe('B rows');
  });

  it('enable() restores the state after something else re-enabled a button', () => {
    const { view, state } = setup();
    void view.load('a');
    state.ready = true;
    view.sync();
    expect(state.ready).toBe(false);
  });
});

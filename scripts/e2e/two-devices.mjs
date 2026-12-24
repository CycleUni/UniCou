/**
 * What a person sees on the way back to a list after somebody else changed it: the list is read again only when something may have
 * changed (app/lib/core/realtime/away_from_list.dart), so nothing may be missed, neither with the live connection open, nor after
 * it was cut, nor while it looks open but nothing gets through.
 *
 *   node scripts/e2e/two-devices.mjs [--lang en]
 */
import { randomUUID } from 'node:crypto';
import { closeBrowser, Person, sleep, until } from './lib/browser.mjs';

const lang = process.argv.includes('--lang') ? process.argv[process.argv.indexOf('--lang') + 1] : 'zh';
const failures = [];
const idem = () => ({ 'Idempotency-Key': randomUUID() });
try {
  const [teacher, student] = await Promise.all([Person.open('teacher', { lang }), Person.open('student', { lang, size: [390, 844] })]);
  // The student's course channel goes through here: Playwright's offline mode leaves an open WebSocket alone.
  let channels = 0;
  let line = 'live'; // 'cut': closed and refused; 'silent': looks open, nothing gets through (a phone that changed networks)
  const open = new Set();
  await student.context.routeWebSocket(/\/courses\//, (ws) => {
    if (line !== 'live') return void ws.close({ code: 1001 });
    channels += 1;
    const server = ws.connectToServer();
    const mine = { ws, mute: false };
    open.add(mine);
    ws.onMessage((m) => mine.mute || server.send(m));
    server.onMessage((m) => mine.mute || ws.send(m));
  });
  const c = await teacher.api('POST', '/courses', { title: `Two devices ${Date.now()}` });
  const C = `/courses/${c.id}`;
  await student.api('POST', '/courses/join', { code: c.join_code, student_no: 'S1' });
  const due = Date.now() + 5 * 86_400_000;
  const LISTS = [
    {
      name: 'announcements',
      make: (title) => teacher.api('POST', `${C}/announcements`, { title, content: 'x', status: 'published' }, idem()),
      edit: (row, title) => teacher.api('PATCH', `/announcements/${row.id}`, { title, rev: row.rev }),
    },
    {
      name: 'assignments',
      make: (title) => teacher.api('POST', `${C}/assignments`, { title, content: 'x', due_at: due, status: 'published' }, idem()),
      edit: (row, title) => teacher.api('PATCH', `/assignments/${row.id}`, { title, rev: row.rev }),
    },
  ];
  for (const list of LISTS) {
    await list.make(`${list.name} to open`);
    const other = await list.make(`${list.name} other`);
    for (const mode of ['live', 'cut', 'silent']) {
      try {
        await student.load(`${C}/${list.name}`);
        await student.see(`${list.name} to open`, { exact: false });
        await sleep(1500); // the course channel opens
        await student.tap(`${list.name} to open`, { exact: false });
        await student.settle();
        const before = channels;
        line = mode;
        for (const w of mode === 'live' ? [] : open) {
          w.mute = true;
          if (mode === 'cut') await w.ws.close({ code: 1001 });
        }
        if (mode !== 'live') open.clear();
        await sleep(500);
        const [added, edited] = [`${list.name} added ${mode}`, `${list.name} edited ${mode}`];
        await list.make(added);
        Object.assign(other, await list.edit(other, edited));
        await sleep(500);
        // Nothing can tell a silent connection from a quiet one: the list is read again once the row was open for a minute.
        if (mode === 'silent') await sleep(61_000);
        const back = Date.now();
        await student.page.goBack();
        if (mode !== 'live') await sleep(1000);
        line = 'live';
        // A new announcement waits behind the "new" chip: reading the list again is what the chip does.
        const seen = async (what) => {
          await student.see(what, { exact: false, timeout: 6000 }).catch(async () => {
            const chip = student.node(/點此顯示|select to show/i, { role: 'button' });
            if (await chip.count()) await chip.click();
            await student.see(what, { exact: false, timeout: 4000 });
          });
        };
        await seen(edited);
        await seen(added);
        const took = Date.now() - back;
        if (mode === 'cut') await until('a new course channel', () => channels > before, { timeout: 40_000 });
        console.log(`ok    ${list.name} ${mode} (seen ${(took / 1000).toFixed(1)} s after going back)`);
      } catch (e) {
        failures.push(`${list.name} ${mode}: ${e.message}`);
        console.log(`FAIL  ${list.name} ${mode}: ${e.message}\n${(await student.text()).slice(0, 600)}`);
        line = 'live';
      }
    }
  }
  await teacher.api('DELETE', C).catch(() => {});
} finally {
  await closeBrowser();
}
process.exit(failures.length > 0 ? 1 : 0);

import { describe, expect, it } from 'vitest';
import { configKeyOf, requestHash, sebJson } from '../../src/services/seb/keys';
import { PData, PDate, buildPlist, parsePlist, type PDict } from '../../src/services/seb/plist';
import { encryptPassword, readSebFile, writeSebFile } from '../../src/services/seb/file';
import { buildConfig } from '../../src/services/seb/config';
import { issueToken, readToken, TOKEN_TTL_MS } from '../../src/services/seb/token';
import { testEnv } from '../helpers/app';

const sha = async (s: string) =>
  [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))]
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');

const SAMPLE = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>startURL</key><string>https://x.edu/a?b=1&amp;c=2</string>
  <key>originatorVersion</key><string>SEB_Win_3.5</string>
  <key>allowQuit</key><true/>
  <key>zoomPercent</key><integer>100</integer>
  <key>batteryChargeThresholdLow</key><real>0.10000000000000001</real>
  <key>emptyDict</key><dict/>
  <key>urlFilterRules</key>
  <array>
    <dict><key>expression</key><string>x.edu</string><key>action</key><integer>1</integer><key>active</key><true/></dict>
  </array>
  <key>blob</key><data>AQID</data>
  <key>when</key><date>2026-01-02T03:04:05Z</date>
</dict></plist>`;

describe('plist', () => {
  it('reads strings with entities, numbers, booleans, arrays, dicts, data and dates', () => {
    const d = parsePlist(SAMPLE);
    expect(d.startURL).toBe('https://x.edu/a?b=1&c=2');
    expect(d.allowQuit).toBe(true);
    expect(d.zoomPercent).toBe(100);
    expect(d.batteryChargeThresholdLow).toBe(0.1);
    expect(d.blob).toBeInstanceOf(PData);
    expect(d.when).toBeInstanceOf(PDate);
    expect((d.urlFilterRules as PDict[])[0]?.expression).toBe('x.edu');
  });

  it('writes what it reads', () => {
    const d = parsePlist(SAMPLE);
    expect(parsePlist(buildPlist(d))).toEqual(d);
  });

  it('refuses things that are not a property list', () => {
    expect(() => parsePlist('<html></html>')).toThrow();
    expect(() => parsePlist('<plist><array/></plist>')).toThrow();
    expect(() => parsePlist('<plist><dict><key>a</key></dict></plist>')).toThrow();
  });

  it('refuses absurd nesting', () => {
    const deep = `<plist>${'<array>'.repeat(200)}${'</array>'.repeat(200)}</plist>`;
    expect(() => parsePlist(deep)).toThrow();
  });
});

describe('Config Key', () => {
  it('is the SHA-256 of the sorted, compact SEB-JSON without originatorVersion and empty dicts', async () => {
    const d = parsePlist(SAMPLE);
    const json =
      '{"allowQuit":true,"batteryChargeThresholdLow":0.1,"blob":"AQID","startURL":"https://x.edu/a?b=1&c=2",' +
      '"urlFilterRules":[{"action":1,"active":true,"expression":"x.edu"}],"when":"2026-01-02T03:04:05Z","zoomPercent":100}';
    expect(sebJson(d)).toBe(json);
    expect(await configKeyOf(d)).toBe(await sha(json));
  });

  it('does not depend on the order the keys were written in', async () => {
    expect(await configKeyOf({ b: 1, a: { d: 1, c: 2 } })).toBe(await configKeyOf({ a: { c: 2, d: 1 }, b: 1 }));
  });

  // SEB sorts with StringComparer.InvariantCulture, not by character code: `allowQuit` comes before `URLFilterEnable`.
  it('orders keys the way SEB does, whatever their case', () => {
    expect(sebJson({ URLFilterEnable: true, urlFilterRules: [], startURL: 'x', allowWLAN: 1, allowWlan: 2, allowQuit: true })).toBe(
      '{"allowQuit":true,"allowWlan":2,"allowWLAN":1,"startURL":"x","URLFilterEnable":true,"urlFilterRules":[]}',
    );
  });

  it('changes when a setting changes', async () => {
    expect(await configKeyOf({ a: true })).not.toBe(await configKeyOf({ a: false }));
  });
});

describe('request hash', () => {
  it('is SHA-256 of the URL without its fragment followed by the key', async () => {
    const key = 'a'.repeat(64);
    expect(await requestHash('https://x.edu/p?q=1#frag', key)).toBe(await sha(`https://x.edu/p?q=1${key}`));
    expect(await requestHash('https://x.edu/p?q=1', key)).toBe(await requestHash('https://x.edu/p?q=1#other', key));
  });
});

describe('.seb files', () => {
  it('round-trips an unencrypted file', async () => {
    const d = parsePlist(SAMPLE);
    const { settings } = await readSebFile(await writeSebFile(d));
    expect(settings).toEqual(d);
  });

  it('reads a bare plist', async () => {
    expect((await readSebFile(new TextEncoder().encode(SAMPLE))).settings.allowQuit).toBe(true);
  });

  it('reads a password-encrypted file and refuses a wrong or missing password', async () => {
    const enc = new TextEncoder();
    const gz = new Uint8Array(
      await new Response(
        new Blob([enc.encode(buildPlist(parsePlist(SAMPLE)))]).stream().pipeThrough(new CompressionStream('gzip')),
      ).arrayBuffer(),
    );
    const blob = await encryptPassword(gz, 'secret');
    const payload = new Uint8Array(4 + blob.length);
    payload.set(enc.encode('pswd'));
    payload.set(blob, 4);
    const file = new Uint8Array(await new Response(new Blob([payload]).stream().pipeThrough(new CompressionStream('gzip'))).arrayBuffer());
    expect((await readSebFile(file, 'secret')).settings.startURL).toBe('https://x.edu/a?b=1&c=2');
    await expect(readSebFile(file, 'wrong')).rejects.toMatchObject({ extra: { reason: 'seb.password' } });
    await expect(readSebFile(file)).rejects.toMatchObject({ extra: { reason: 'seb.password' } });
  });

  it('refuses certificate-encrypted and garbage files', async () => {
    const gz = new Uint8Array(
      await new Response(
        new Blob([new TextEncoder().encode('pkhs....')]).stream().pipeThrough(new CompressionStream('gzip')),
      ).arrayBuffer(),
    );
    await expect(readSebFile(gz)).rejects.toMatchObject({ extra: { reason: 'seb.unsupported' } });
    await expect(readSebFile(new TextEncoder().encode('nonsense'))).rejects.toMatchObject({ extra: { reason: 'seb.template' } });
  });
});

describe('generated settings', () => {
  const base = { templateXml: null, quitHash: null, origin: 'https://x.edu', courseId: 'c1', activityId: 'a1' } as const;

  it('points SEB at the exam, sends the exam key and filters to the site', () => {
    const c = buildConfig({ ...base, options: { allowed_hosts: ['accounts.google.com'], view_mode: 'fullscreen', allow_quit: false } });
    expect(c).toMatchObject({
      startURL: 'https://x.edu/courses/c1/exam/a1',
      quitURL: 'https://x.edu/seb/quit',
      sendBrowserExamKey: true,
      URLFilterEnable: true,
      allowQuit: false,
      browserViewMode: 1,
      examSessionClearCookiesOnStart: true,
    });
    expect((c.urlFilterRules as PDict[]).map((r) => r.expression)).toEqual(['https://x.edu/*', 'accounts.google.com']);
  });

  it('is always in full screen, whatever an older App or the template says', () => {
    const windowed = `<plist version="1.0"><dict><key>browserViewMode</key><integer>0</integer></dict></plist>`;
    expect(buildConfig({ ...base, options: {} }).browserViewMode).toBe(1);
    expect(buildConfig({ ...base, options: { view_mode: 'window' } }).browserViewMode).toBe(1);
    expect(buildConfig({ ...base, templateXml: windowed, options: {} }).browserViewMode).toBe(1);
    // The teacher's own file, unchanged on request.
    expect(buildConfig({ ...base, templateXml: windowed, options: { use_template_as_is: true } }).browserViewMode).toBe(0);
  });

  it('keeps what the template sets unless an option overrides it, and can use the template as is', () => {
    const tpl = '<plist><dict><key>allowSpellCheck</key><true/><key>showTaskBar</key><true/></dict></plist>';
    const merged = buildConfig({ ...base, templateXml: tpl, options: { show_taskbar: false } });
    expect(merged).toMatchObject({ allowSpellCheck: true, showTaskBar: false });
    expect(buildConfig({ ...base, templateXml: tpl, options: { use_template_as_is: true } })).toEqual(parsePlist(tpl));
  });

  it("carries the template's application lists into the generated file", () => {
    const tpl =
      '<plist><dict><key>prohibitedProcesses</key><array><dict><key>active</key><true/><key>executable</key><string>TeamViewer.exe</string></dict></array>' +
      '<key>permittedProcesses</key><array><dict><key>active</key><true/><key>executable</key><string>calc.exe</string></dict></array></dict></plist>';
    const out = buildConfig({ ...base, templateXml: tpl, options: {} });
    expect(out.prohibitedProcesses).toEqual([{ active: true, executable: 'TeamViewer.exe' }]);
    expect(out.permittedProcesses).toEqual([{ active: true, executable: 'calc.exe' }]);
  });

  it("adds prohibited and permitted programs to the template's lists", () => {
    const tpl =
      '<plist><dict><key>prohibitedProcesses</key><array><dict><key>active</key><true/><key>os</key><integer>1</integer><key>identifier</key><string></string><key>executable</key><string>TeamViewer.exe</string></dict></array></dict></plist>';
    const out = buildConfig({
      ...base,
      templateXml: tpl,
      options: { prohibited_processes: ['teamviewer.exe', 'AnyDesk.exe', 'com.apple.Safari'], permitted_processes: ['calc.exe'] },
    });
    const pro = out.prohibitedProcesses as PDict[];
    expect(pro.map((p) => p.executable || p.identifier)).toEqual(['TeamViewer.exe', 'AnyDesk.exe', 'com.apple.Safari']);
    expect(pro[1]).toMatchObject({ active: true, os: 1, strongKill: true, identifier: '' });
    expect(pro[2]).toMatchObject({ os: 0, identifier: 'com.apple.Safari', executable: '' });
    expect(out.permittedProcesses).toEqual([expect.objectContaining({ executable: 'calc.exe', title: 'calc.exe', os: 1, active: true })]);
  });

  it('writes no program lists when none are set', () => {
    const out = buildConfig({ ...base, options: {} });
    expect(out).not.toHaveProperty('prohibitedProcesses');
    expect(out).not.toHaveProperty('permittedProcesses');
  });

  it('stores the quit password hash', () => {
    expect(buildConfig({ ...base, options: {}, quitHash: 'abc' }).hashedQuitPassword).toBe('abc');
  });
});

describe('download token', () => {
  it('names the activity and the student, and expires', async () => {
    const env = testEnv();
    const at = Date.now();
    const t = await issueToken(env, 'a1', 'u1', null, at);
    expect(await readToken(env, t, at + 1000)).toEqual({ activityId: 'a1', userId: 'u1', loginId: null });
    const withLogin = await issueToken(env, 'a1', 'u1', 'l1', at);
    expect(await readToken(env, withLogin, at + 1000)).toEqual({ activityId: 'a1', userId: 'u1', loginId: 'l1' });
    expect(await readToken(env, withLogin.replace('.l1.', '.l2.'), at + 1000)).toBeNull();
    expect(await readToken(env, t, at + TOKEN_TTL_MS + 1)).toBeNull();
  });

  it('refuses a changed token', async () => {
    const env = testEnv();
    const t = await issueToken(env, 'a1', 'u1', null, Date.now());
    expect(await readToken(env, t.replace('.a1.', '.a2.'), Date.now())).toBeNull();
    expect(await readToken(env, `${t}x`, Date.now())).toBeNull();
    expect(await readToken(env, 'nonsense', Date.now())).toBeNull();
  });
});

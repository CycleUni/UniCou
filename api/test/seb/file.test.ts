import { d1 } from '../pg';
import { describe, expect, it, vi } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { decryptPassword, encryptPassword, readSebFile, writeSebFile } from '../../src/services/seb/file';
import { configKeyOf } from '../../src/services/seb/keys';
import { parsePlist } from '../../src/services/seb/plist';

const SAMPLE = parsePlist(
  '<plist><dict><key>startURL</key><string>https://x.edu/courses/c/exam/a</string><key>allowQuit</key><false/></dict></plist>',
);

const enc = new TextEncoder();
const pipe = async (b: Uint8Array, s: CompressionStream | DecompressionStream) =>
  new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(s)).arrayBuffer());

/** PBKDF2-HMAC-SHA1, 10 000 rounds, 32 bytes: what SEB for Windows (Rfc2898DeriveBytes) and RNCryptor use. */
async function derive(password: string, salt: Uint8Array): Promise<ArrayBuffer> {
  const base = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveBits']);
  return crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-1', salt: salt as BufferSource, iterations: 10000 }, base, 256);
}

describe('password-encrypted .seb (RNCryptor data format v2/v3, as SEB writes it)', () => {
  it('writes version 2, options 1 (password), two 8-byte salts, a 16-byte IV and an HMAC over everything before it', async () => {
    const plain = enc.encode('hello SEB');
    const blob = await encryptPassword(plain, 'proctor-pw');
    expect([blob[0], blob[1]]).toEqual([0x02, 0x01]);
    // AES-CBC with PKCS#7: 9 bytes become one 16-byte block.
    expect(blob.length).toBe(2 + 8 + 8 + 16 + 16 + 32);
    const hmacKey = await crypto.subtle.importKey(
      'raw',
      await derive('proctor-pw', blob.slice(10, 18)),
      { name: 'HMAC', hash: 'SHA-256' },
      false,
      ['sign'],
    );
    const tag = new Uint8Array(await crypto.subtle.sign('HMAC', hmacKey, blob.slice(0, blob.length - 32)));
    expect([...blob.slice(blob.length - 32)]).toEqual([...tag]);
    const aesKey = await crypto.subtle.importKey('raw', await derive('proctor-pw', blob.slice(2, 10)), 'AES-CBC', false, ['decrypt']);
    const out = await crypto.subtle.decrypt({ name: 'AES-CBC', iv: blob.slice(18, 34) }, aesKey, blob.slice(34, blob.length - 32));
    expect(new TextDecoder().decode(out)).toBe('hello SEB');
  });

  it('uses fresh salts and IV every time', async () => {
    const a = await encryptPassword(enc.encode('x'), 'pw');
    const b = await encryptPassword(enc.encode('x'), 'pw');
    expect([...a.slice(2, 34)]).not.toEqual([...b.slice(2, 34)]);
  });

  it('a file written with a password is gzip(pswd + blob(gzip(plist))) and reads back only with that password', async () => {
    const file = await writeSebFile(SAMPLE, 'proctor-pw');
    const outer = await pipe(file, new DecompressionStream('gzip'));
    expect(new TextDecoder().decode(outer.slice(0, 4))).toBe('pswd');
    expect([outer[4], outer[5]]).toEqual([0x02, 0x01]);
    expect((await readSebFile(file, 'proctor-pw')).settings).toEqual(SAMPLE);
    await expect(readSebFile(file, 'wrong')).rejects.toMatchObject({ extra: { reason: 'seb.password' } });
    await expect(readSebFile(file)).rejects.toMatchObject({ extra: { reason: 'seb.password' } });
  });

  it('refuses a blob whose HMAC covers the ciphertext only (RNCryptor v1, which no SEB writes or opens)', async () => {
    const blob = await encryptPassword(enc.encode('hello SEB'), 'proctor-pw');
    const hmacKey = await crypto.subtle.importKey(
      'raw',
      await derive('proctor-pw', blob.slice(10, 18)),
      { name: 'HMAC', hash: 'SHA-256' },
      false,
      ['sign'],
    );
    const v1 = blob.slice();
    v1[0] = 0x01;
    v1.set(new Uint8Array(await crypto.subtle.sign('HMAC', hmacKey, blob.slice(34, blob.length - 32))), blob.length - 32);
    await expect(decryptPassword(v1, 'proctor-pw')).rejects.toMatchObject({ extra: { reason: 'seb.password' } });
    expect(new TextDecoder().decode(await decryptPassword(blob, 'proctor-pw'))).toBe('hello SEB');
  });

  it('without a password the file stays plnd', async () => {
    const outer = await pipe(await writeSebFile(SAMPLE), new DecompressionStream('gzip'));
    expect(new TextDecoder().decode(outer.slice(0, 4))).toBe('plnd');
  });
});

const ITEMS = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] }];
const b64 = (b: Uint8Array) => btoa(String.fromCharCode(...b));
const prefixOf = async (file: Response) =>
  new TextDecoder().decode((await pipe(new Uint8Array(await file.arrayBuffer()), new DecompressionStream('gzip'))).slice(0, 4));

async function exam(settings: Record<string, unknown>): Promise<{ lc: LiveCourse; aid: string; student: Record<string, string> }> {
  const lc = await liveCourse(1);
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items: ITEMS },
    headers: lc.staffHeaders,
  });
  const aid = (await res.json<{ id: string }>()).id;
  await playQuestion(lc, { id: aid } as Question);
  const put = await call('PUT', `/activities/${aid}/seb/settings`, { body: settings, headers: lc.staffHeaders });
  expect(put.status).toBe(200);
  return { lc, aid, student: await bearer(lc.students[0] as { id: string }) };
}

/** The file behind a student's launch link. */
async function launchFile(aid: string, student: Record<string, string>): Promise<Response> {
  const l = await (await call('POST', `/activities/${aid}/seb/launch`, { headers: student })).json<{ download_url: string }>();
  return call('GET', `/seb/config/${l.download_url.split('/').pop() as string}`, { browser: false });
}

describe('proctor password (encrypted settings files)', () => {
  it('is off by default: the files stay plnd', async () => {
    const x = await exam({ mode: 'required' });
    const j = await (
      await call('GET', `/activities/${x.aid}/seb/settings`, { headers: x.lc.staffHeaders })
    ).json<Record<string, unknown>>();
    expect(j.has_proctor_password).toBe(false);
    expect(await prefixOf(await call('GET', `/activities/${x.aid}/seb/config`, { headers: x.lc.staffHeaders }))).toBe('plnd');
  });

  it('encrypts the class file and every student file with it; the Config Key stays that of the settings', async () => {
    const x = await exam({ mode: 'required', proctor_password: 'Room-204!' });
    const put = await call('GET', `/activities/${x.aid}/seb/settings`, { headers: x.lc.staffHeaders });
    const text = await put.text();
    expect(text).not.toContain('Room-204!');
    const j = JSON.parse(text) as { has_proctor_password: boolean; config_key: string };
    expect(j.has_proctor_password).toBe(true);

    const cls = await call('GET', `/activities/${x.aid}/seb/config`, { headers: x.lc.staffHeaders });
    const clsBytes = new Uint8Array(await cls.clone().arrayBuffer());
    expect(await prefixOf(cls)).toBe('pswd');
    await expect(readSebFile(clsBytes)).rejects.toMatchObject({ extra: { reason: 'seb.password' } });
    expect(await configKeyOf((await readSebFile(clsBytes, 'Room-204!')).settings)).toBe(j.config_key);

    const own = await launchFile(x.aid, x.student);
    const ownBytes = new Uint8Array(await own.clone().arrayBuffer());
    expect(await prefixOf(own)).toBe('pswd');
    expect((await readSebFile(ownBytes, 'Room-204!')).settings.startURL).toMatch(/exam_login=el1\./);
  });

  it('uses fixed salts per exam and file content (keys derived once per isolate), a fresh IV per file', async () => {
    const x = await exam({ mode: 'required', proctor_password: 'Room-204!' });
    const blob = async (r: Response) => (await pipe(new Uint8Array(await r.arrayBuffer()), new DecompressionStream('gzip'))).slice(4);
    const a = await blob(await launchFile(x.aid, x.student));
    const b = await blob(await launchFile(x.aid, x.student));
    const cls = await blob(await call('GET', `/activities/${x.aid}/seb/config`, { headers: x.lc.staffHeaders }));
    expect([...a.slice(2, 18)]).toEqual([...b.slice(2, 18)]);
    expect([...a.slice(2, 18)]).toEqual([...cls.slice(2, 18)]);
    expect([...a.slice(18, 34)]).not.toEqual([...b.slice(18, 34)]);
    // Another exam, or other file content, gets other salts.
    const y = await exam({ mode: 'required', proctor_password: 'Room-204!' });
    const c = await blob(await launchFile(y.aid, y.student));
    expect([...c.slice(2, 18)]).not.toEqual([...a.slice(2, 18)]);
    await call('PUT', `/activities/${x.aid}/seb/settings`, {
      body: { mode: 'required', options: { allow_quit: false } },
      headers: x.lc.staffHeaders,
    });
    const d = await blob(await launchFile(x.aid, x.student));
    expect([...d.slice(2, 18)]).not.toEqual([...a.slice(2, 18)]);
  });

  it('is stored sealed, never as given, and only staff learn that one is set', async () => {
    const x = await exam({ mode: 'required', proctor_password: 'Room-204!' });
    const row = await d1.prepare('SELECT * FROM seb_settings WHERE activity_id = ?').bind(x.aid).first();
    expect(JSON.stringify(row)).not.toContain('Room-204!');
    expect(row?.proctor_password_sealed).toMatch(/^v1\./);
    const status = await (await call('GET', `/activities/${x.aid}/seb/status`, { headers: x.student })).text();
    expect(status).not.toContain('proctor');
  });

  it('absent keeps it, null removes it', async () => {
    const x = await exam({ mode: 'required', proctor_password: 'Room-204!' });
    const keep = await call('PUT', `/activities/${x.aid}/seb/settings`, { body: { mode: 'required' }, headers: x.lc.staffHeaders });
    expect((await keep.json<{ has_proctor_password: boolean }>()).has_proctor_password).toBe(true);
    const off = await call('PUT', `/activities/${x.aid}/seb/settings`, {
      body: { mode: 'required', proctor_password: null },
      headers: x.lc.staffHeaders,
    });
    expect((await off.json<{ has_proctor_password: boolean }>()).has_proctor_password).toBe(false);
    expect(await prefixOf(await call('GET', `/activities/${x.aid}/seb/config`, { headers: x.lc.staffHeaders }))).toBe('plnd');
  });

  it('takes printable ASCII only (SEB for macOS reads other characters differently)', async () => {
    const lc = await liveCourse(1);
    const aid = (
      await (
        await call('POST', `/courses/${lc.cid}/activities`, { body: { kind: 'exam', title: 'M', items: ITEMS }, headers: lc.staffHeaders })
      ).json<{
        id: string;
      }>()
    ).id;
    for (const bad of ['考場密碼', 'tab\there', 'abc']) {
      const res = await call('PUT', `/activities/${aid}/seb/settings`, {
        body: { mode: 'required', proctor_password: bad },
        headers: lc.staffHeaders,
      });
      expect(res.status).toBe(400);
    }
  });

  it('an encrypted template reaches students encrypted with the proctor password, not the template’s own', async () => {
    const x = await exam({ mode: 'required', proctor_password: 'Room-204!' });
    const tpl = parsePlist('<plist><dict><key>allowSpellCheck</key><true/></dict></plist>');
    const up = await call('PUT', `/activities/${x.aid}/seb/template`, {
      headers: x.lc.staffHeaders,
      body: { file: b64(await writeSebFile(tpl, 'template-pw')), password: 'template-pw' },
    });
    expect(up.status).toBe(200);
    const own = new Uint8Array(await (await launchFile(x.aid, x.student)).arrayBuffer());
    await expect(readSebFile(own, 'template-pw')).rejects.toMatchObject({ extra: { reason: 'seb.password' } });
    expect((await readSebFile(own, 'Room-204!')).settings.allowSpellCheck).toBe(true);
  });

  it('refuses to hand out a file it cannot encrypt (the sealed password no longer opens) rather than an open one', async () => {
    const x = await exam({ mode: 'required', proctor_password: 'Room-204!' });
    await d1.prepare("UPDATE seb_settings SET proctor_password_sealed = 'v1.AAAA.AAAA' WHERE activity_id = ?").bind(x.aid).run();
    const res = await call('GET', `/activities/${x.aid}/seb/config`, { headers: x.lc.staffHeaders });
    expect(res.status).toBe(409);
    expect((await launchFile(x.aid, x.student)).status).toBe(409);
  });
});

describe('hostile settings files', () => {
  /** Runs `fn` counting the bytes every DecompressionStream puts out. */
  async function inflated(fn: () => Promise<unknown>): Promise<number> {
    const Real = DecompressionStream;
    let produced = 0;
    vi.stubGlobal(
      'DecompressionStream',
      class {
        readonly writable: WritableStream;
        readonly readable: ReadableStream;
        constructor(format: 'gzip') {
          const inner = new Real(format);
          this.writable = inner.writable;
          this.readable = inner.readable.pipeThrough(
            new TransformStream<Uint8Array, Uint8Array>({
              transform(chunk, controller) {
                produced += chunk.byteLength;
                controller.enqueue(chunk);
              },
            }),
          );
        }
      },
    );
    try {
      await fn();
    } finally {
      vi.unstubAllGlobals();
    }
    return produced;
  }
  const gz = (b: Uint8Array) => pipe(b, new CompressionStream('gzip'));
  const prefixed = (prefix: string, body: Uint8Array) => {
    const out = new Uint8Array(prefix.length + body.length);
    out.set(enc.encode(prefix), 0);
    out.set(body, prefix.length);
    return out;
  };

  it('stops inflating at the size limit, in either gzip layer', async () => {
    const zeros = new Uint8Array(64 * 1024 * 1024);
    const refused = (file: Uint8Array) =>
      inflated(() => expect(readSebFile(file)).rejects.toMatchObject({ extra: { reason: 'seb.template' } }));
    expect(await refused(await gz(zeros))).toBeLessThan(8 * 1024 * 1024);
    expect(await refused(await gz(prefixed('plnd', await gz(zeros))))).toBeLessThan(8 * 1024 * 1024);
  });

  it('refuses a truncated gzip file', async () => {
    const file = await writeSebFile(SAMPLE);
    await expect(readSebFile(file.slice(0, file.length - 12))).rejects.toMatchObject({ extra: { reason: 'seb.template' } });
  });

  it('skips comments, processing instructions and the doctype, and drops a `<` that opens nothing', () => {
    const xml =
      '<?xml version="1.0"?><!DOCTYPE plist><!-- <dict> ?> --><plist version="a>' +
      '<dict ><key>a</key><string>x<!-- c -->y</string><key>b</key><true /></dict></plist><!-- never closed <? <!DOCTYPE <a ';
    expect({ ...parsePlist(xml) }).toEqual({ a: 'xy', b: true });
    expect({ ...parsePlist('<plist><dict><key>a</key><string><!--></string></dict></plist>') }).toEqual({ a: '!-->' });
  });

  it('reads unclosed comments, instructions, doctypes and tags in linear time', () => {
    const t0 = performance.now();
    for (const open of ['<!--', '<?', '<!DOCTYPE', '<a ']) {
      expect(() => parsePlist(open.repeat(Math.ceil(200_000 / open.length)))).toThrow('not a property list');
    }
    expect(performance.now() - t0).toBeLessThan(1000);
  });
});

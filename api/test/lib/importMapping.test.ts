/** SDD §22.116: the import's mapping module and its configuration schema, hostile input included. */
import { describe, expect, it } from 'vitest';
import { MAPPING_LIMITS, mapRow, parsePeriodRange, type FieldSpec, type MappingConfig } from '../../src/lib/importMapping';
import { mappingConfig } from '../../src/schemas/imports';

type Member = Extract<MappingConfig, { kind: 'member' }>;

const member = (over: Partial<Member['fields']> = {}, read: MappingConfig['read'] = 'columns'): MappingConfig => ({
  read,
  kind: 'member',
  fields: {
    course_code: { from: 'code' },
    course_title: { from: 'title' },
    role: { from: 'role' },
    email: { from: 'email' },
    name: { from: 'name' },
    student_no: { from: 'no' },
    ...over,
  },
});
const base = { code: 'CS1', title: '程式設計', role: 'student', email: 'A@Example.edu', name: ' 王小明 ', no: '001' };
const errorsOf = (input: unknown, config: MappingConfig, periods?: string[]) => {
  const out = mapRow(input, config, periods);
  return out.ok ? [] : out.errors.map((e) => `${e.field} ${e.code}`);
};

describe('a member row', () => {
  it('is read by column name, trimmed, with the address in lower case and leading zeros kept', () => {
    expect(mapRow(base, member())).toEqual({
      ok: true,
      row: {
        kind: 'member',
        course_code: 'CS1',
        course_title: '程式設計',
        role: 'student',
        email: 'a@example.edu',
        name: '王小明',
        student_no: '001',
      },
    });
  });

  it('leaves out what is empty', () => {
    const out = mapRow({ ...base, name: '', no: undefined }, member());
    expect(out.ok && Object.keys(out.row)).toEqual(['kind', 'course_code', 'course_title', 'role', 'email']);
  });

  it.each<[string, FieldSpec['transform'], unknown, string]>([
    ['upper', { kind: 'upper' }, 'cs1', 'CS1'],
    ['lower', { kind: 'lower' }, 'CS1', 'cs1'],
    ['prefix', { kind: 'prefix', value: '1151-' }, 'CS1', '1151-CS1'],
    ['suffix', { kind: 'suffix', value: '-A' }, 'CS1', 'CS1-A'],
    ['split', { kind: 'split', separator: '/', part: 1 }, 'x/ CS1 /y', 'CS1'],
    ['values', { kind: 'values', table: { '7': 'CS1' } }, 7, 'CS1'],
  ])('%s', (_, transform, value, want) => {
    const out = mapRow({ ...base, code: value }, member({ course_code: { from: 'code', transform } }));
    expect(out.ok && out.row.course_code).toBe(want);
  });

  it('builds the address from the student number', () => {
    const config = member({ email: { student_no_domain: 'Stu.Example.edu' } });
    const out = mapRow(base, config);
    expect(out.ok && out.row.kind === 'member' && out.row.email).toBe('001@stu.example.edu');
    expect(errorsOf({ ...base, no: '' }, config)).toEqual(['email required']);
    expect(errorsOf({ ...base, no: 'a b' }, config)).toEqual(['email invalid_email']);
  });

  it('reads a path, and only its own properties', () => {
    const config = member({ course_code: { from: 'a.b.0' } }, 'paths');
    const input = { ...base, a: { b: ['CS9'] } };
    expect(mapRow(input, config).ok).toBe(true);
    for (const from of ['a.toString', 'a.b.map', 'missing.x'])
      expect(errorsOf(input, member({ course_code: { from } }, 'paths'))[0]).toMatch(/^course_code (required|not_text)$/);
  });

  it('refuses the way into an object’s machinery', () => {
    const input = JSON.parse('{"__proto__": {"x": "1"}, "a": {"constructor": "2"}}') as unknown;
    for (const from of ['__proto__.x', 'a.constructor', 'constructor.prototype', 'a..b', 'x.'.repeat(11) + 'y'])
      expect(errorsOf(input, member({ course_code: { from } }, 'paths'))).toContain('course_code bad_path');
    expect(errorsOf(input, member({ course_code: { from: '__proto__' } }))).toContain('course_code bad_path');
    expect(({} as Record<string, unknown>)['x']).toBeUndefined();
  });

  it.each<[string, unknown, string]>([
    ['an object', { x: 1 }, 'not_text'],
    ['an array', ['CS1'], 'not_text'],
    ['not a number', Number.NaN, 'not_text'],
    ['U+0000', 'a\0b', 'not_text'],
    ['half a surrogate pair', 'a\ud800', 'not_text'],
    ['a huge value', 'x'.repeat(MAPPING_LIMITS.value + 1), 'too_long'],
    ['a long code', 'x'.repeat(61), 'too_long'],
    ['nothing', '   ', 'required'],
    ['null', null, 'required'],
  ])('%s is refused', (_, value, code) => {
    expect(errorsOf({ ...base, code: value }, member())).toEqual([`course_code ${code}`]);
  });

  it('lists every problem of the row, and does not turn an empty cell into a value', () => {
    expect(errorsOf({}, member({ course_code: { from: 'code', transform: { kind: 'prefix', value: 'X' } } }))).toEqual([
      'course_code required',
      'course_title required',
      'role required',
      'email required',
    ]);
    expect(errorsOf({ ...base, role: 'owner', email: 'a@b' }, member())).toEqual(['role invalid_role', 'email invalid_email']);
    expect(errorsOf(base, member({ role: { from: 'role', transform: { kind: 'values', table: {} } } }))).toEqual(['role unknown_value']);
    expect(errorsOf(base, member({ role: { from: 'role', transform: { kind: 'split', separator: '/', part: 3 } } }))).toEqual([
      'role split_missing',
    ]);
    // A value table is not looked up through the prototype.
    expect(errorsOf({ ...base, role: 'toString' }, member({ role: { from: 'role', transform: { kind: 'values', table: {} } } }))).toEqual([
      'role unknown_value',
    ]);
    for (const input of [null, 7, 'row', [base]]) expect(mapRow(input, member()).ok).toBe(false);
  });
});

describe('periods', () => {
  const codes = ['1', '2', '3', '4', 'Z', 'A', 'D5-6'];
  it.each<[string, string | null]>([
    ['3', '3 3'],
    [' z ', 'Z Z'],
    ['2-4', '2 4'],
    ['2~4', '2 4'],
    ['2,3,4', '2 4'],
    ['2、3', '2 3'],
    ['d5-6', 'D5-6 D5-6'],
    ['2,4', null],
    ['4-2', null],
    ['9', null],
    ['2-', null],
    ['', null],
  ])('%j', (value, want) => {
    const out = parsePeriodRange(value, codes);
    expect(out && `${out.from} ${out.to}`).toBe(want);
  });

  const meeting = (periods: Partial<Extract<MappingConfig, { kind: 'meeting' }>['fields']>): MappingConfig => ({
    read: 'columns',
    kind: 'meeting',
    fields: {
      course_code: { from: 'code' },
      course_title: { from: 'title' },
      weekday: { from: 'day' },
      period_from: { from: 'p' },
      ...periods,
    },
  });

  it('reads one cell with both ends, or two cells', () => {
    const one = meeting({ period_from: { from: 'p', transform: { kind: 'periods' } }, place: { from: 'room' } });
    expect(mapRow({ ...base, day: '5', p: '3,4', room: 'B101' }, one, codes)).toEqual({
      ok: true,
      row: { kind: 'meeting', course_code: 'CS1', course_title: '程式設計', weekday: 5, period_from: '3', period_to: '4', place: 'B101' },
    });
    const two = meeting({ period_to: { from: 'q' } });
    expect(mapRow({ ...base, day: 1, p: '1', q: '3' }, two, codes).ok).toBe(true);
    expect(errorsOf({ ...base, day: '8', p: '3', q: '1' }, two, codes)).toEqual(['weekday invalid_weekday', 'period_to invalid_period']);
    expect(errorsOf({ ...base, day: '1', p: '1-2', q: '3' }, two, codes)).toEqual(['period_from invalid_period']);
    expect(errorsOf({ ...base, day: '1', p: '1', q: '3' }, two, [])).toEqual(['period_from invalid_period', 'period_to invalid_period']);
  });
});

describe('the configuration', () => {
  const ok = (c: unknown) => mappingConfig.safeParse(c).success;
  it('takes what the module takes', () => {
    expect(ok(member())).toBe(true);
    expect(ok(member({ email: { student_no_domain: 'stu.example.edu' } }, 'paths'))).toBe(true);
  });

  it.each<[string, unknown]>([
    ['an unknown key', { ...member(), extra: 1 }],
    ['an unknown field', member({ grade: { from: 'g' } } as unknown as Partial<Member['fields']>)],
    ['an unknown transform', member({ role: { from: 'r', transform: { kind: 'eval' } as unknown as FieldSpec['transform'] } })],
    ['a long column name', member({ role: { from: 'x'.repeat(MAPPING_LIMITS.from + 1) } })],
    ['a long prefix', member({ role: { from: 'r', transform: { kind: 'prefix', value: 'x'.repeat(MAPPING_LIMITS.affix + 1) } } })],
    ['a long separator', member({ role: { from: 'r', transform: { kind: 'split', separator: 'x'.repeat(11), part: 0 } } })],
    ['a far part', member({ role: { from: 'r', transform: { kind: 'split', separator: ',', part: MAPPING_LIMITS.splitPart } } })],
    [
      'a big table',
      member({
        role: {
          from: 'r',
          transform: {
            kind: 'values',
            table: Object.fromEntries(Array.from({ length: MAPPING_LIMITS.values + 1 }, (_, i) => [String(i), 'x'])),
          },
        },
      }),
    ],
    ['a refused path', member({ role: { from: 'a.__proto__' } }, 'paths')],
    ['a deep path', member({ role: { from: 'a.'.repeat(MAPPING_LIMITS.pathSegments) + 'b' } }, 'paths')],
    ['a domain with an @', member({ email: { student_no_domain: 'a@b.edu' } })],
  ])('refuses %s', (_, config) => {
    expect(ok(config)).toBe(false);
  });
});

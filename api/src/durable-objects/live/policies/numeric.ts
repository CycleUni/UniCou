/**
 * Parametric numeric questions (P1-6, SDD §22.53.3) — pure. The teacher writes the prompt with `{{a}}` placeholders,
 * gives each variable a range and writes the answer as a formula. Each respondent's values are derived from who they are
 * and which run it is, so the same person always sees the same numbers, and every accepted answer stores the values
 * it was marked with.
 */

export interface NumericVariable {
  name: string;
  min: number;
  max: number;
  /** Values are min, min + step, … up to max. */
  step: number;
  /** Decimal places shown and used in the formula. */
  decimals: number;
}

export interface NumericSpec {
  variables: NumericVariable[];
  formula: string;
  /** `abs`: within value of the answer; `rel`: within value × |answer| (0.01 = 1 %). */
  tolerance: { mode: 'abs' | 'rel'; value: number };
}

export type Values = Record<string, number>;

// ── formula (own parser: nothing is ever eval'ed) ───────
/**
 * `result`, or 0 when it is no more than the rounding of binary fractions of `size` (0.1 + 0.2 − 0.3 leaves 5.6e-17). Only where a
 * result can cancel out: a product or a quotient as small as 4.8e-19 is meant.
 */
const cancelled = (result: number, size: number) => (Number.isFinite(result) && Math.abs(result) <= 1e-14 * Math.abs(size) ? 0 : result);
/** A function that is 0 where its argument is not (sin at pi): the argument is what was rounded. Capped, or sin(1e12) would be 0. */
const byArgument = (fn: (x: number) => number) => (x: number) => cancelled(fn(x), Math.min(Math.abs(x), 1000));

const FUNCTIONS: Record<string, { args: number; fn: (...a: number[]) => number }> = {
  sqrt: { args: 1, fn: Math.sqrt },
  abs: { args: 1, fn: Math.abs },
  ln: { args: 1, fn: (x) => cancelled(Math.log(x), 1) },
  log: { args: 1, fn: (x) => cancelled(Math.log10(x), 1) },
  exp: { args: 1, fn: Math.exp },
  sin: { args: 1, fn: byArgument(Math.sin) },
  cos: { args: 1, fn: byArgument(Math.cos) },
  tan: { args: 1, fn: byArgument(Math.tan) },
  asin: { args: 1, fn: Math.asin },
  // Next to its zero it is as the root of the distance: 1 − 1.1e-16 would give 1.5e-8.
  acos: { args: 1, fn: (x) => (cancelled(1 - x, 1) === 0 ? 0 : Math.acos(x)) },
  atan: { args: 1, fn: Math.atan },
  round: { args: 1, fn: Math.round },
  floor: { args: 1, fn: Math.floor },
  ceil: { args: 1, fn: Math.ceil },
  min: { args: 2, fn: Math.min },
  max: { args: 2, fn: Math.max },
};
const CONSTANTS: Record<string, number> = { pi: Math.PI, e: Math.E };
const MAX_DEPTH = 30;

export const isReservedName = (name: string) => Object.hasOwn(FUNCTIONS, name) || Object.hasOwn(CONSTANTS, name);

type Expr = (v: Values) => number;

/**
 * Parses `+ - * / ^`, parentheses, numbers, the variables in `names`, `pi`, `e` and the functions above.
 * Null when the text is not such a formula.
 */
export function parseFormula(text: string, names: ReadonlySet<string>): Expr | null {
  const tokens = text.match(/\s*(?:\d+(?:\.\d*)?(?:[eE][+-]?\d+)?|\.\d+|[A-Za-z_]\w*|\S)/g)?.map((t) => t.trim()) ?? [];
  let at = 0;
  let depth = 0;
  const fail = (): never => {
    throw new SyntaxError('formula');
  };
  const eat = (t: string) => (tokens[at] === t ? (at++, true) : false);
  const need = (t: string) => {
    if (!eat(t)) fail();
  };

  const sum = (): Expr => {
    if (++depth > MAX_DEPTH) fail();
    const first = product();
    const rest: { sign: 1 | -1; term: Expr }[] = [];
    for (;;) {
      if (eat('+')) rest.push({ sign: 1, term: product() });
      else if (eat('-')) rest.push({ sign: -1, term: product() });
      else break;
    }
    depth--;
    if (rest.length === 0) return first;
    return (v) => {
      let total = first(v);
      // Against the largest number on the way: 1000000 + 0.1 - 1000000 - 0.1 leaves the rounding of the million.
      let size = Math.abs(total);
      let whole = Number.isSafeInteger(total);
      for (const { sign, term } of rest) {
        const x = sign * term(v);
        total += x;
        size = Math.max(size, Math.abs(x), Math.abs(total));
        whole &&= Number.isSafeInteger(x) && Number.isSafeInteger(total);
      }
      // Whole numbers are never rounded: what is left of them is meant.
      return whole ? total : cancelled(total, size);
    };
  };
  const product = (): Expr => {
    let left = signed();
    for (;;) {
      const l = left;
      if (eat('*')) {
        const r = signed();
        left = (v) => l(v) * r(v);
      } else if (eat('/')) {
        const r = signed();
        left = (v) => l(v) / r(v);
      } else return left;
    }
  };
  // -2^2 is -4, as in mathematics.
  const signed = (): Expr => {
    if (++depth > MAX_DEPTH) fail();
    let out: Expr;
    if (eat('-')) {
      const x = signed();
      out = (v) => -x(v);
    } else if (eat('+')) out = signed();
    else out = power();
    depth--;
    return out;
  };
  const power = (): Expr => {
    const base = atom();
    if (!eat('^')) return base;
    const exponent = signed();
    return (v) => base(v) ** exponent(v);
  };
  const atom = (): Expr => {
    const t = tokens[at++] ?? fail();
    if (t === '(') {
      const inner = sum();
      need(')');
      return inner;
    }
    if (/^\.?\d/.test(t)) {
      const n = Number(t);
      return () => n;
    }
    if (names.has(t)) return (v) => v[t] as number;
    if (Object.hasOwn(CONSTANTS, t)) {
      const n = CONSTANTS[t] as number;
      return () => n;
    }
    if (!Object.hasOwn(FUNCTIONS, t)) return fail();
    const f = FUNCTIONS[t] as (typeof FUNCTIONS)[string];
    need('(');
    const args = [sum()];
    while (eat(',')) args.push(sum());
    need(')');
    if (args.length !== f.args) fail();
    return (v) => f.fn(...args.map((a) => a(v)));
  };

  try {
    const out = sum();
    return at === tokens.length ? out : null;
  } catch (e) {
    if (e instanceof SyntaxError) return null;
    throw e;
  }
}

// ── values ──────────────────────────────────────────────
function hash32(text: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 0x01000193);
  // Spread the last characters over all bits.
  h = Math.imul(h ^ (h >>> 16), 0x85ebca6b);
  h = Math.imul(h ^ (h >>> 13), 0xc2b2ae35);
  return (h ^ (h >>> 16)) >>> 0;
}

/** What one respondent's values for one item of one run are derived from. */
export const valueSeed = (activityId: string, runNo: number, respondentKey: string) => `${activityId}:${runNo}:${respondentKey}`;
export const itemSeed = (seed: string, itemId: string) => `${seed}:${itemId}`;

/** How many values a variable can take. */
export const choiceCount = (v: NumericVariable) => Math.floor((v.max - v.min) / v.step + 1e-9) + 1;

const rounded = (n: number, decimals: number) => Number(n.toFixed(decimals));

/** The values for `seed`: the same seed always gives the same values. */
export function drawValues(spec: Pick<NumericSpec, 'variables'>, seed: string): Values {
  return Object.fromEntries(
    spec.variables.map((v) => [v.name, rounded(v.min + (hash32(`${seed}:${v.name}`) % choiceCount(v)) * v.step, v.decimals)]),
  );
}

const PLACEHOLDER = /\{\{\s*([A-Za-z_]\w*)\s*\}\}/g;

export const placeholdersOf = (prompt: string): string[] => [...prompt.matchAll(PLACEHOLDER)].map((m) => m[1] as string);

export function fillPrompt(prompt: string, spec: Pick<NumericSpec, 'variables'>, values: Values): string {
  const decimals = new Map(spec.variables.map((v) => [v.name, v.decimals]));
  return prompt.replace(PLACEHOLDER, (whole, name: string) => {
    const d = decimals.get(name);
    const x = values[name];
    return d === undefined || x === undefined ? whole : x.toFixed(d);
  });
}

/** Placeholders hidden, for places that show a question without belonging to anybody (titles). */
export const maskPlaceholders = (text: string) => text.replace(PLACEHOLDER, '?');

/** The right answer for these values; null when the formula gives no finite number. */
export function expectedAnswer(spec: NumericSpec, values: Values): number | null {
  const expr = parseFormula(spec.formula, new Set(spec.variables.map((v) => v.name)));
  if (expr === null) return null;
  const n = expr(values) + 0; // never -0
  if (!Number.isFinite(n)) return null;
  // 12 significant digits: 0.1 + 0.2 reads 0.3. As it is when it is whole, and when that would make it whole although it is not
  // (10^12 / 3): `isWithin` takes a whole number literally. 1e-13 is far more than binary rounding leaves.
  const short = Number(n.toPrecision(12));
  const madeWhole = Number.isInteger(short) && Math.abs(short - n) > 1e-13 * Math.abs(n);
  return Number.isSafeInteger(n) || madeWhole ? n : short;
}

export function isWithin(answer: number, expected: number, tolerance: NumericSpec['tolerance']): boolean {
  const size = Math.abs(expected);
  const allowed = tolerance.mode === 'abs' ? tolerance.value : tolerance.value * size;
  // What "exactly" means. A whole number can be typed as it is. Of any other, nine decimals (nine digits when it is large) are
  // enough, but never more than a millionth of the answer: 0 is not 4.8e-19.
  const slack = Number.isSafeInteger(expected) ? 1e-9 * Math.min(1, size) : Math.min(1e-9 * Math.max(1, size), 1e-6 * size);
  // The ends of an allowance belong to it, although 0.4 − 0.3 is a little more than 0.1.
  const ends = allowed > 0 ? Number.EPSILON * (Math.abs(answer) + size + allowed) : 0;
  return Math.abs(answer - expected) <= allowed + slack + ends;
}

/** Value sets checked one by one when there are no more than this; above it, a sample. */
const CHECK_ALL_MAX = 5000;

/** Whether the formula gives a number: for every value set when they are few, else the extremes and a few hundred. */
export function alwaysFinite(spec: NumericSpec): boolean {
  const total = spec.variables.reduce((n, v) => n * choiceCount(v), 1);
  const at = (pick: (v: NumericVariable) => number) =>
    Object.fromEntries(spec.variables.map((v) => [v.name, rounded(v.min + pick(v) * v.step, v.decimals)]));
  let sets: Values[];
  if (total <= CHECK_ALL_MAX) {
    sets = Array.from({ length: total }, (_, n) => {
      let rest = n;
      return at((v) => {
        const k = rest % choiceCount(v);
        rest = Math.floor(rest / choiceCount(v));
        return k;
      });
    });
  } else {
    sets = [at(() => 0), at((v) => choiceCount(v) - 1)];
    for (let i = 0; i < 300; i++) sets.push(drawValues(spec, `check-${i}`));
  }
  // One parse for all of them.
  const expr = parseFormula(spec.formula, new Set(spec.variables.map((v) => v.name)));
  return expr !== null && sets.every((values) => Number.isFinite(expr(values)));
}

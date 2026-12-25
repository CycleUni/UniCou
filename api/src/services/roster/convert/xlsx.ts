/**
 * Number cells of a roster xlsx (SDD §22.87): Excel may store a long student number as `1.1201020304E+11` or `10900001.0`. Text
 * cells are not touched, so leading zeros and numbers such as `112E05` stay as typed.
 */
/** Formats a numeric xlsx cell as a plain integer when it is a whole number (no exponent or `.0` decimals). */
export function formatNumericCell(raw: string): string {
  const s = raw.trim();
  const m = /^([+-]?)(\d+)(?:\.(\d+))?(?:[eE]([+-]?\d+))?$/.exec(s);
  if (m === null) return raw;
  const sign = m[1] === '-' ? '-' : '';
  const intPart = m[2] ?? '';
  const fracPart = m[3] ?? '';
  const expStr = m[4];
  if (fracPart === '' && expStr === undefined) return s;
  const exp = expStr === undefined ? 0 : Number(expStr);
  if (!Number.isSafeInteger(exp)) return raw;
  const digits = intPart + fracPart;
  const pos = intPart.length + exp;
  if (pos > 30) return raw;
  if (pos <= 0) return /^0+$/.test(digits) ? '0' : s;
  if (pos >= digits.length) {
    const out = `${digits}${'0'.repeat(pos - digits.length)}`.replace(/^0+(?=\d)/, '');
    return out === '0' ? '0' : `${sign}${out}`;
  }
  const whole = digits.slice(0, pos).replace(/^0+(?=\d)/, '');
  const frac = digits.slice(pos);
  if (!/^0*$/.test(frac)) return s;
  return whole === '0' ? '0' : `${sign}${whole}`;
}

import { describe, expect, it } from 'vitest';
import { unregisteredIn } from '../../scripts/error-code-scan';

const known = new Set(['auth.errInvalidCredentials', 'common.errValidation']);

describe('error-code scan', () => {
  it('reports unregistered literals and accepts registered ones', () => {
    expect(unregisteredIn(`throw new AppError('auth.errInvalidCredentials'); x("users.errGone")`, known)).toEqual(['users.errGone']);
    expect(unregisteredIn('`common.errValidation`', known)).toEqual([]);
  });

  it('skips only the marked foreign block', () => {
    const src = [
      '// error-codes:foreign-begin',
      "const MAP = { 'auth.errIdTokenInvalid': 'x' };",
      '// error-codes:foreign-end',
      "throw new AppError('auth.errAfter');",
    ].join('\n');
    expect(unregisteredIn(src, known)).toEqual(['auth.errAfter']);
  });

  it('refuses a block that is never closed (it would hide everything below it)', () => {
    expect(unregisteredIn("// error-codes:foreign-begin\n'a.errB'", known)).toEqual([
      'error-codes:foreign-begin without error-codes:foreign-end',
    ]);
  });
});

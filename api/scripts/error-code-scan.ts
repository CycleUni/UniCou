/**
 * Finds quoted `<domain>.err<Name>` literals that are not registered. Lines between `// error-codes:foreign-begin` and
 * `// error-codes:foreign-end` are skipped: they name codes of ANOTHER system on purpose (UniAuth's wire codes, which
 * src/services/accounts/uniauth.ts maps onto UniCou's), so they must not be registered here. Pure (no fs), so it is unit-tested.
 */
export const FOREIGN_BEGIN = 'error-codes:foreign-begin';
export const FOREIGN_END = 'error-codes:foreign-end';

export function unregisteredIn(text: string, known: ReadonlySet<string>): string[] {
  const found: string[] = [];
  let foreign = false;
  for (const line of text.split('\n')) {
    if (line.includes(FOREIGN_BEGIN)) foreign = true;
    else if (line.includes(FOREIGN_END)) foreign = false;
    if (foreign) continue;
    for (const m of line.matchAll(/['"`]([a-z][a-zA-Z]*\.err[A-Z][A-Za-z0-9]*)['"`]/g)) {
      const code = m[1] ?? '';
      if (!known.has(code)) found.push(code);
    }
  }
  if (foreign) found.push(`${FOREIGN_BEGIN} without ${FOREIGN_END}`);
  return found;
}

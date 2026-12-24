/** Entry of the script the web App loads when a roster file is picked (/roster/convert.js, scripts/build-site.sh). */
import { convertRoster } from './convert';
import { RosterFileError } from './error';

/** JSON, so that the Dart side needs no typed bindings: `{source, rows}` or `{error: <validation key>}`. */
function convert(bytes: Uint8Array): string {
  try {
    return JSON.stringify(convertRoster(bytes));
  } catch (e) {
    return JSON.stringify({ error: e instanceof RosterFileError ? e.key : 'roster.validation.fileUnreadable' });
  }
}

(globalThis as unknown as { UniCouRoster: { convert: typeof convert } }).UniCouRoster = { convert };

/**
 * SEB keys and request hashes (docs/05-seb-api.md §2). The Config Key follows SEB's published algorithm: the settings
 * without `originatorVersion` and without empty dictionaries, as JSON with sorted keys, no whitespace and no escaping,
 * hashed with SHA-256 and written as lowercase hex.
 */
import { sha256Hex } from '../../lib/crypto';
import { PData, PDate, type PDict, type PValue } from './plist';

function canonical(v: PValue): string {
  if (typeof v === 'string') return `"${v}"`;
  if (typeof v === 'boolean') return v ? 'true' : 'false';
  if (typeof v === 'number') return String(v);
  if (v instanceof PDate) return `"${v.iso}"`;
  if (v instanceof PData) return `"${v.base64}"`;
  if (Array.isArray(v)) return `[${v.map(canonical).join(',')}]`;
  return dictJson(v);
}

function isEmptyDict(v: PValue): boolean {
  return typeof v === 'object' && !(v instanceof PDate) && !(v instanceof PData) && !Array.isArray(v) && dictEntries(v).length === 0;
}

/** SEB for Windows sorts keys with `StringComparer.InvariantCulture`: letters first, case only breaks a tie. */
const keyOrder = new Intl.Collator('en');

function dictEntries(d: PDict): [string, PValue][] {
  return Object.keys(d)
    .sort(keyOrder.compare)
    .map((k): [string, PValue] => [k, d[k] as PValue])
    .filter(([, v]) => !isEmptyDict(v));
}

function dictJson(d: PDict): string {
  return `{${dictEntries(d)
    .map(([k, v]) => `"${k}":${canonical(v)}`)
    .join(',')}}`;
}

/** The SEB-JSON text of a settings dictionary. */
export function sebJson(settings: PDict): string {
  const { originatorVersion: _skip, ...rest } = settings;
  return dictJson(rest);
}

export function configKeyOf(settings: PDict): Promise<string> {
  return sha256Hex(sebJson(settings));
}

/** What SEB sends for a key: SHA-256 of the absolute URL (no fragment) followed by the key's hex text. */
export function requestHash(url: string, keyHex: string): Promise<string> {
  const hash = url.indexOf('#');
  return sha256Hex((hash < 0 ? url : url.slice(0, hash)) + keyHex);
}

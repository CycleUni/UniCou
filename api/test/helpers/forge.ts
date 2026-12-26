/**
 * The same signed value (`….<signature>`) with another signature. Its first character always becomes a different one: an ending put in
 * place of the old one may be what was there already, and then nothing was forged.
 */
export function withOtherSignature(signed: string): string {
  const at = signed.lastIndexOf('.') + 1;
  return `${signed.slice(0, at)}${signed[at] === 'A' ? 'B' : 'A'}${signed.slice(at + 1)}`;
}

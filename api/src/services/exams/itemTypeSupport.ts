/**
 * An App says which newer question types it can show (SDD §22.53.4): `X-UniCou-Item-Types: hotspot,numeric`. An older
 * App sends nothing; opening an exam paper that needs one is then refused with the 426 it already turns into its
 * "please update" dialog, rather than showing it a text box that can never be right. The header only serves
 * compatibility (it can be forged, like `X-UniCou-App`).
 */
import { AppError } from '../../lib/errors';
import { isNewItemType } from '../../durable-objects/live/policies/questionTypes';

export const ITEM_TYPES_HEADER = 'X-UniCou-Item-Types';

export function assertItemTypes(header: string | null | undefined, items: readonly { type: string }[]): void {
  const known = new Set((header ?? '').split(',').map((s) => s.trim()));
  if (items.some((i) => isNewItemType(i.type) && !known.has(i.type))) throw new AppError('exam.errAppUpdateRequired');
}

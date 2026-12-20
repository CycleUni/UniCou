/**
 * Question types beyond the first four (SDD §22.53) — pure, shared by the DO and the D1 paths. Their definition (the
 * "spec") holds the answer key, so it only ever leaves the server for staff or after reveal.
 */
import { expectedAnswer, isWithin, type NumericSpec, type Values } from './numeric';
import { storedOrdering, type OrderingDraft, type OrderingSpec } from './ordering';

/** Types added after the first release. An App that does not say it knows them cannot show them. */
export const NEW_ITEM_TYPES = ['hotspot', 'numeric', 'ordering'] as const;
export type NewItemType = (typeof NEW_ITEM_TYPES)[number];
export type ItemType = 'single' | 'multi' | 'text' | 'image' | NewItemType;

export const isNewItemType = (type: string): type is NewItemType => (NEW_ITEM_TYPES as readonly string[]).includes(type);

// ── image hotspot (P1-5) ────────────────────────────────
/** Coordinates are fractions of the image: x, w and r of its width; y and h of its height. */
export type HotspotRegion =
  { shape: 'rect'; x: number; y: number; w: number; h: number } | { shape: 'circle'; x: number; y: number; r: number };

export interface HotspotSpec {
  /** Image height ÷ width, so that distances are the same in both directions. */
  aspect: number;
  /** How far outside a region still counts, as a fraction of the image width. */
  tolerance: number;
  /** The correct regions; none = no key (a "where would you click" question). */
  regions: HotspotRegion[];
}

export interface Point {
  x: number;
  y: number;
}

export function hitsRegion(region: HotspotRegion, p: Point, aspect: number, tolerance: number): boolean {
  // Everything in units of the image width.
  const py = p.y * aspect;
  const slack = tolerance + 1e-9;
  if (region.shape === 'circle') return Math.hypot(p.x - region.x, py - region.y * aspect) <= region.r + slack;
  const dx = Math.max(region.x - p.x, 0, p.x - (region.x + region.w));
  const dy = Math.max(region.y * aspect - py, 0, py - (region.y + region.h) * aspect);
  return Math.hypot(dx, dy) <= slack;
}

// ── shared ──────────────────────────────────────────────
export interface SpecItem {
  type: string;
  hotspot?: HotspotSpec | null | undefined;
  numeric?: NumericSpec | null | undefined;
  ordering?: OrderingDraft | null | undefined;
}

/** The spec fields of a stored item, to spread into its in-memory form. */
export function specFields(
  type: string,
  specJson: string | null | undefined,
): { hotspot?: HotspotSpec; numeric?: NumericSpec; ordering?: OrderingSpec } {
  if (specJson === null || specJson === undefined) return {};
  if (type === 'hotspot') return { hotspot: JSON.parse(specJson) as HotspotSpec };
  if (type === 'numeric') return { numeric: JSON.parse(specJson) as NumericSpec };
  if (type === 'ordering') return { ordering: JSON.parse(specJson) as OrderingSpec };
  return {};
}

/** What activity_items stores for an item: the legacy `type`, and the newer one beside it. */
export function storedType(item: SpecItem): {
  type: 'single' | 'multi' | 'text' | 'image';
  extType: 'hotspot' | 'numeric' | null;
  /** Types after those two (migration 0001_init.sql). */
  extKind: 'ordering' | null;
  specJson: string | null;
} {
  const { type } = item;
  if (!isNewItemType(type)) return { type: type as 'single' | 'multi' | 'text' | 'image', extType: null, extKind: null, specJson: null };
  if (type === 'ordering')
    return { type: 'text', extType: null, extKind: type, specJson: item.ordering ? JSON.stringify(storedOrdering(item.ordering)) : null };
  const spec = type === 'hotspot' ? item.hotspot : item.numeric;
  return { type: 'text', extType: type, extKind: null, specJson: spec ? JSON.stringify(spec) : null };
}

/** Whether a newer-type item has an answer key (so answers are right or wrong, and scored). */
export function hasSpecKey(item: SpecItem): boolean {
  if (item.type === 'hotspot') return (item.hotspot?.regions.length ?? 0) > 0;
  return item.type === 'numeric' && item.numeric != null;
}

/**
 * Right (true) or wrong (false) for an accepted answer of a newer type; null without a key. A numeric answer carries
 * the values its respondent was given, so marking it again gives the same result.
 */
export function markSpecAnswer(item: SpecItem, answerJson: string): boolean | null {
  if (!hasSpecKey(item)) return null;
  const answer = JSON.parse(answerJson) as { point?: Point; number?: number; vars?: Values };
  if (item.type === 'numeric') {
    const spec = item.numeric as NumericSpec;
    const expected = answer.vars === undefined ? null : expectedAnswer(spec, answer.vars);
    return expected !== null && answer.number !== undefined && isWithin(answer.number, expected, spec.tolerance);
  }
  const spec = item.hotspot as HotspotSpec;
  const { point } = answer;
  return point !== undefined && spec.regions.some((r) => hitsRegion(r, point, spec.aspect, spec.tolerance));
}

/** Automatic score of a newer-type answer: full points or 0; null without a key or points. */
export function scoreSpecAnswer(item: SpecItem & { points?: number | null | undefined }, answerJson: string): number | null {
  const ok = markSpecAnswer(item, answerJson);
  const points = item.points ?? null;
  return ok === null || points === null ? null : ok ? points : 0;
}

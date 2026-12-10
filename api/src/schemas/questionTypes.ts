import { z } from 'zod';
import { POLICY } from '../lib/policy';

const BAD_REGION = 'activities.validation.hotspotRegion';
const unit = z.number(BAD_REGION).min(0, BAD_REGION).max(1, BAD_REGION);
const size = z.number(BAD_REGION).min(POLICY.HOTSPOT_MIN_SIZE, BAD_REGION).max(1, BAD_REGION);

const region = z.discriminatedUnion(
  'shape',
  [
    z.strictObject({ shape: z.literal('rect', BAD_REGION), x: unit, y: unit, w: size, h: size }, BAD_REGION),
    z.strictObject({ shape: z.literal('circle', BAD_REGION), x: unit, y: unit, r: size }, BAD_REGION),
  ],
  BAD_REGION,
);

/** P1-5 (SDD §22.53.2): the correct regions of an image hotspot item. */
export const hotspotInput = z.strictObject(
  {
    aspect: z.number(BAD_REGION).min(0.05, BAD_REGION).max(20, BAD_REGION),
    tolerance: z
      .number(BAD_REGION)
      .min(0, 'activities.validation.hotspotTolerance')
      .max(POLICY.HOTSPOT_TOLERANCE_MAX, 'activities.validation.hotspotTolerance')
      .default(0),
    regions: z.array(region, BAD_REGION).max(POLICY.HOTSPOT_REGIONS_MAX, 'activities.validation.hotspotTooManyRegions').default([]),
  },
  BAD_REGION,
);

/** A tap on the image: fractions of its width and height. */
export const pointAnswer = z.strictObject({
  point: z.strictObject({ x: z.number().min(0).max(1), y: z.number().min(0).max(1) }),
});

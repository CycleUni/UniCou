import * as z from 'zod';
import { alwaysFinite, choiceCount, isReservedName, parseFormula, placeholdersOf } from '../durable-objects/live/policies/numeric';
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

// ── parametric numeric (P1-6, SDD §22.53.3) ─────────────
const BAD_VARIABLE = 'activities.validation.numericVariable';
const BAD_TOLERANCE = 'activities.validation.numericTolerance';
const bounded = z.number(BAD_VARIABLE).min(-1e9, BAD_VARIABLE).max(1e9, BAD_VARIABLE);

const variable = z
  .strictObject(
    {
      name: z
        .string(BAD_VARIABLE)
        .regex(/^[A-Za-z][A-Za-z0-9_]{0,15}$/, BAD_VARIABLE)
        .refine((n) => !isReservedName(n), BAD_VARIABLE),
      min: bounded,
      max: bounded,
      step: z.number(BAD_VARIABLE).positive(BAD_VARIABLE).max(1e9, BAD_VARIABLE),
      decimals: z.number(BAD_VARIABLE).int(BAD_VARIABLE).min(0, BAD_VARIABLE).max(6, BAD_VARIABLE),
    },
    BAD_VARIABLE,
  )
  .refine((v) => v.max >= v.min && choiceCount(v) <= POLICY.NUMERIC_CHOICES_MAX, BAD_VARIABLE);

export const numericInput = z
  .strictObject(
    {
      variables: z
        .array(variable, BAD_VARIABLE)
        .max(POLICY.NUMERIC_VARIABLES_MAX, 'activities.validation.numericTooManyVariables')
        .refine((v) => new Set(v.map((x) => x.name)).size === v.length, BAD_VARIABLE),
      formula: z
        .string('activities.validation.numericFormula')
        .trim()
        .min(1, 'activities.validation.numericFormula')
        .max(POLICY.NUMERIC_FORMULA_MAX_CHARS, 'activities.validation.numericFormula'),
      tolerance: z.strictObject(
        { mode: z.enum(['abs', 'rel'], BAD_TOLERANCE), value: z.number(BAD_TOLERANCE).min(0, BAD_TOLERANCE).max(1e9, BAD_TOLERANCE) },
        BAD_TOLERANCE,
      ),
    },
    'activities.validation.numericFormula',
  )
  .superRefine((spec, ctx) => {
    const names = new Set(spec.variables.map((v) => v.name));
    if (parseFormula(spec.formula, names) === null)
      ctx.addIssue({ code: 'custom', path: ['formula'], message: 'activities.validation.numericFormula' });
    else if (!alwaysFinite(spec)) ctx.addIssue({ code: 'custom', path: ['formula'], message: 'activities.validation.numericNotFinite' });
  });

/** Every `{{name}}` of a prompt must be one of the variables. */
export const unknownPlaceholder = (prompt: string, spec: { variables: { name: string }[] }) =>
  placeholdersOf(prompt).some((name) => !spec.variables.some((v) => v.name === name));

export const numberAnswer = z.strictObject({ number: z.number().min(-1e15).max(1e15) });

/** The editor's "show me some students' versions". */
export const numericPreviewBody = z.strictObject({
  prompt: z.string().max(POLICY.PROMPT_MAX_CHARS, 'activities.validation.promptTooLong').default(''),
  numeric: numericInput,
});
export type NumericPreviewInput = z.output<typeof numericPreviewBody>;

// ── ordering (P1-31, SDD §22.59) ────────────────────────
const BAD_STEP = 'activities.validation.orderingStep';
const STEP_COUNT = 'activities.validation.orderingStepCount';
const BAD_GROUP = 'activities.validation.orderingInterchangeable';

export const orderingInput = z
  .strictObject(
    {
      steps: z
        .array(
          z.strictObject(
            {
              // Sent back by an editor that read the item (as is `shown`); the server gives new ones.
              id: z.string(BAD_STEP).max(16, BAD_STEP).optional(),
              text: z.string(BAD_STEP).trim().min(1, BAD_STEP).max(POLICY.ORDERING_STEP_MAX_CHARS, BAD_STEP),
            },
            BAD_STEP,
          ),
          STEP_COUNT,
        )
        .min(POLICY.ORDERING_STEPS_MIN, STEP_COUNT)
        .max(POLICY.ORDERING_STEPS_MAX, STEP_COUNT)
        // Two cards reading the same could not be told apart, yet only one of them would be in the right place.
        .refine((v) => new Set(v.map((x) => x.text)).size === v.length, 'activities.validation.orderingDuplicate'),
      interchangeable: z
        .array(z.number(BAD_GROUP).int(BAD_GROUP).min(0, BAD_GROUP), BAD_GROUP)
        .max(POLICY.ORDERING_STEPS_MAX, BAD_GROUP)
        .default([]),
      shown: z.array(z.string().max(16)).max(POLICY.ORDERING_STEPS_MAX).optional(),
    },
    STEP_COUNT,
  )
  .refine(
    ({ steps, interchangeable: g }) => {
      if (g.length === 0) return true;
      const sorted = [...g].sort((a, b) => a - b);
      // One group: two or more neighbouring steps, never all of them (every order would then be right).
      return g.length >= 2 && g.length < steps.length && sorted.every((n, i) => n < steps.length && n === (sorted[0] as number) + i);
    },
    { error: BAD_GROUP, path: ['interchangeable'] },
  );

/** The student's order of the step ids, and the one they are least sure about. */
export const orderAnswer = z.strictObject({
  order: z.array(z.string().max(16)).min(1).max(POLICY.ORDERING_STEPS_MAX),
  unsure: z.string().max(16).optional(),
});

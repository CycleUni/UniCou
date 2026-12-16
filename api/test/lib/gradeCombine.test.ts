/** The cases the App's grade what-if must reproduce too (app/test/features/grades/grade_whatif_test.dart). */
import { describe, expect, it } from 'vitest';
import cases from '../../../app/test/fixtures/grade_combine.json';
import { DEFAULT_GRADE_CONFIG, GRADE_COMPONENTS, type GradeComponent } from '../../src/schemas/grades';
import { combine, type ComponentScores } from '../../src/services/grades/grades';

describe('combine(), shared cases with the App', () => {
  it.each(cases)('$name', ({ components, scores, total }) => {
    const of = (k: GradeComponent) => components.find((c) => c.key === k);
    const weights = Object.fromEntries(GRADE_COMPONENTS.map((k) => [k, of(k)?.weight ?? 0])) as Record<GradeComponent, number>;
    const available = new Set(GRADE_COMPONENTS.filter((k) => of(k)?.available));
    expect(combine({ ...DEFAULT_GRADE_CONFIG, weights }, available, scores as unknown as ComponentScores)).toBe(total);
  });
});

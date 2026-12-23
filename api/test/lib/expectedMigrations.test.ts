import { expect, it } from 'vitest';
import { EXPECTED_MIGRATIONS } from '../../src/services/system/health';

it('/health expects every migration of this build', () => {
  const files = Object.keys(import.meta.glob('../../src/db/migrations/*.sql')).map((path) => path.split('/').pop());
  expect([...EXPECTED_MIGRATIONS]).toEqual(files.sort());
});

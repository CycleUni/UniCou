/** The switch for ordering questions (P1-31, SDD §22.59.4). Off: none can be written, opened or scheduled. */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';

export const orderingEnabled = (env: Env) => env.ORDERING_ENABLED === '1';

export function assertOrderingEnabled(env: Env, items: readonly { type: string }[] | undefined): void {
  if (orderingEnabled(env)) return;
  const fields = Object.fromEntries(
    (items ?? []).flatMap((it, i) => (it.type === 'ordering' ? [[`items.${i}.type`, 'activities.validation.orderingDisabled']] : [])),
  );
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
}

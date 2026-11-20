/** Per-course live interaction DO (SDD §10). Skeleton only — implemented in M2-B02. */
import { DurableObject } from 'cloudflare:workers';
import type { Env } from '../../env';

export class CourseLive extends DurableObject<Env> {
  override fetch(): Response {
    return new Response(null, { status: 501 });
  }
}

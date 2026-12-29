/**
 * The mark a web sign-out leaves in the browser (SDD §6.2): signing out of UniCou does not sign out of CycleUni, whose sign-in page
 * would answer for the same person at once. While the mark is there, a sign-in through CycleUni has to be a new one:
 *  - the App, the console and the MCP server ask for it (`prompt=login&fresh=1`);
 *  - the API refuses a code of a CycleUni sign-in that is older than the mark (redeemUniauthCode), whoever asked for it.
 * It holds the time of the sign-out (epoch ms), no secret and nobody's name. The next web session removes it.
 */
import { cookieValues } from './cookies';

export const COOKIE_SIGNED_OUT = 'uc_signed_out';
/** As long as a CycleUni sign-in can live (UniAuth's SESSION_TTL): after that there is none left to answer. */
export const SIGNED_OUT_MAX_AGE = 30 * 24 * 60 * 60;

/** When this browser signed out last; undefined without a mark. A time still to come is none of ours: it would refuse every sign-in. */
export function signedOutAt(header: string | undefined, now: number): number | undefined {
  const times = cookieValues(header, COOKIE_SIGNED_OUT)
    .filter((v) => /^\d{1,15}$/.test(v))
    .map(Number)
    .filter((t) => t <= now);
  return times.length === 0 ? undefined : Math.max(...times);
}

/** When a revealed key reaches a student: one rule for the live channel (CourseLive) and the REST reads. */

/** A run from its opening until it settled: what is being handed in may still arrive, or still has to be written. */
export const LIVE = ['open', 'closing', 'flushing', 'flush_failed'] as const;
export const isLive = (phase: string) => (LIVE as readonly string[]).includes(phase);

/**
 * Whether the key (and the class's results) stay from a student although the teacher revealed them: until the run settled,
 * from everyone who has not answered, and in an exam from everybody (SDD §22.25). Not only while it is open: a hand-in is
 * still taken in the grace after the end, and one key let out then is an answer for whoever has not sent theirs.
 */
export const keyHeld = (kind: string, phase: string, answered: boolean) => isLive(phase) && (kind === 'exam' || !answered);

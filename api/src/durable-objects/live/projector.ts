/**
 * The projector remote (SDD §22.51.1): which activity (and which item of a set) a teacher's projector shows.
 * One cursor per account per course, so a teacher's phone drives their own projector and nobody else's. It holds
 * ids only, never question content (SDD §22.45), and touches nothing students receive.
 */
import type { Store } from './store';

export interface ProjectorCursor {
  activity_id: string;
  item: number;
}

export interface ProjectorState {
  activity_id: string | null;
  item: number;
  /** Projector pages of this account connected to the course right now. */
  screens: number;
}

export const PROJECTOR_EVENT = 'projector.cursor';

interface Socket {
  ws: WebSocket;
  att: { uid: string; staff: boolean; view: string };
}

/** Read, or with [set] write and tell every staff socket of this account (the projector and the remote). */
export function projectorCursor(
  store: Store,
  sockets: Socket[],
  userId: string,
  set: ProjectorCursor | undefined,
  ts: number,
): ProjectorState {
  if (set !== undefined) store.setMeta(keyOf(userId), JSON.stringify({ activity_id: set.activity_id, item: set.item }));
  const mine = socketsOf(sockets, userId);
  const state = stateOf(store, mine, userId);
  if (set !== undefined) {
    // Connection-local (seq 0): not buffered or replayed; a reconnecting page reads the cursor again.
    tell(mine, state, ts);
  }
  return state;
}

/** A projector page came or went: this account's other staff pages (the remote) hear it now, not at their next poll. */
export function projectorSeen(store: Store, sockets: Socket[], userId: string, ts: number): void {
  const mine = socketsOf(sockets, userId);
  // Not the projectors: a page just opened may still be on its way to say what it shows, and must not follow the last one.
  const others = mine.filter(({ att }) => att.view !== 'projector');
  if (others.length > 0) tell(others, stateOf(store, mine, userId), ts);
}

const keyOf = (userId: string) => `projector:${userId}`;

const socketsOf = (sockets: Socket[], userId: string) =>
  sockets.filter(({ ws, att }) => att.uid === userId && att.staff && ws.readyState === WebSocket.READY_STATE_OPEN);

function stateOf(store: Store, mine: Socket[], userId: string): ProjectorState {
  const saved = store.meta(keyOf(userId));
  const cursor = saved === null ? null : (JSON.parse(saved) as ProjectorCursor);
  return {
    activity_id: cursor?.activity_id ?? null,
    item: cursor?.item ?? 0,
    screens: mine.filter(({ att }) => att.view === 'projector').length,
  };
}

function tell(to: Socket[], state: ProjectorState, ts: number): void {
  const msg = JSON.stringify({ v: 1, type: PROJECTOR_EVENT, seq: 0, ts, data: state });
  for (const { ws } of to) {
    try {
      ws.send(msg);
    } catch {
      // already closing
    }
  }
}

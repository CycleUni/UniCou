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
  const key = `projector:${userId}`;
  if (set !== undefined) store.setMeta(key, JSON.stringify({ activity_id: set.activity_id, item: set.item }));
  const saved = store.meta(key);
  const cursor = saved === null ? null : (JSON.parse(saved) as ProjectorCursor);
  const mine = sockets.filter(({ ws, att }) => att.uid === userId && att.staff && ws.readyState === WebSocket.READY_STATE_OPEN);
  const state: ProjectorState = {
    activity_id: cursor?.activity_id ?? null,
    item: cursor?.item ?? 0,
    screens: mine.filter(({ att }) => att.view === 'projector').length,
  };
  if (set !== undefined) {
    // Connection-local (seq 0): not buffered or replayed; a reconnecting page reads the cursor again.
    const msg = JSON.stringify({ v: 1, type: PROJECTOR_EVENT, seq: 0, ts, data: state });
    for (const { ws } of mine) {
      try {
        ws.send(msg);
      } catch {
        // already closing
      }
    }
  }
  return state;
}

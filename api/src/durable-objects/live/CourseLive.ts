/**
 * CourseLive — one Durable Object per course (SDD §10). Owns every live unit (attendance now; activities
 * from M3) from `open` until D1 verifies the flushed data and flips the unit to `closed`.
 *
 * Invariants
 *  - Accepted writes (check-in, overrides) are committed to DO storage inside transactionSync BEFORE replying.
 *  - No D1 writes happen while a unit is open, except the synchronous open itself.
 *  - The only way D1 reaches `closed` is the verification statement (counts + rev sum must match the seal).
 *  - All state needed to resume lives in DO storage; the alarm is re-derived from it after every step.
 */
import { DurableObject } from 'cloudflare:workers';
import type { Env } from '../../env';
import { attendCode, codeExpiresInMs, codeStep } from '../../lib/attendCode';
import { dbOf } from '../../lib/faults';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { now as clockNow } from '../../lib/time';
import { backoffDelay, flushJitter } from './policies/backoff';
import { judgeCheckIn, type AttendanceConfig, type Geo } from './policies/checkIn';
import { chunkRows } from './policies/chunk';
import { wsAllow, type WindowState } from './policies/wsRate';
import { CLOSE, fail, isStaffRole, ok, SUBPROTOCOL, type Actor, type Audience, type CloseReason, type RpcResult } from './protocol';
import { Store, type CheckinRow, type UnitRow } from './store';
import { d1Status, flushChunkStmt, openStmt, statusRank, statusStmt, verifyStmts } from './units/attendance';

interface Attachment {
  uid: string;
  staff: boolean;
  name: string;
  device: string | null;
  connectedAt: number;
  expiresAt: number;
  view: 'console' | 'projector' | 'student';
  rate: WindowState;
}

export interface OpenAttendanceInput {
  courseId: string;
  attendanceId: string;
  title: string;
  mode: 'quick' | 'gps';
  onTimeMin: number;
  lateMin: number;
  recordLate: boolean;
  codeRequired: boolean;
  radiusM: number;
  center: { lat: number; lng: number; accuracy_m: number } | null;
  rosterCount: number;
  classSessionId: string | null;
}

export interface CheckInInput {
  courseId: string;
  attendanceId: string;
  actor: Actor;
  geo?: Geo;
  deviceId: string | null;
  idemKey: string;
  bodyHash: string;
}

export interface CheckInResult {
  status: 'on_time' | 'late' | 'absent' | 'leave';
  checked_in_at: number | null;
  gps_flag: CheckinRow['gps_flag'];
  replayed: boolean;
}

export interface OverrideInput {
  courseId: string;
  attendanceId: string;
  userId: string;
  expectedRev: number;
  status?: 'on_time' | 'late' | 'absent' | 'leave';
  leaveType?: string | null;
  gpsFlag?: 'confirmed';
  actor: Actor;
}

export type LiveRecord = Omit<CheckinRow, 'lseq' | 'attendance_id'>;

export interface SnapshotAttendance {
  attendance_id: string;
  phase: string;
  title: string;
  mode: 'quick' | 'gps';
  opened_at: number;
  on_time_until: number;
  closes_at: number;
  code_required: boolean;
  counts?: Record<string, number>;
  mine?: { status: string; checked_in_at: number | null; gps_flag: string } | null;
}

export interface Snapshot {
  server_now: number;
  attendance: SnapshotAttendance[];
}

export type ReadAttendanceResult = { gone: true } | { gone: false; phase: string; records: LiveRecord[]; counts: Record<string, number> };

const LIVE_KINDS = ['open', 'closing', 'flushing', 'flush_failed'];

function cfgOf(u: UnitRow): AttendanceConfig {
  return JSON.parse(u.config_json) as AttendanceConfig;
}

function toLive(r: CheckinRow): LiveRecord {
  const { lseq: _l, attendance_id: _a, ...rest } = r;
  return rest;
}

export class CourseLive extends DurableObject<Env> {
  private readonly store: Store;
  private chain: Promise<unknown> = Promise.resolve();

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.store = new Store(ctx.storage.sql);
    this.store.init();
    // Heartbeats never wake the object (SDD §10.8).
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'));
  }

  private get db(): D1Database {
    return dbOf(this.env.DB);
  }

  private bindCourse(courseId: string): void {
    const current = this.store.meta('course_id');
    if (current === null) this.store.setMeta('course_id', courseId);
    else if (current !== courseId) throw new Error('CourseLive course mismatch');
  }

  private courseId(): string {
    return this.store.meta('course_id') ?? '';
  }

  /** Serialise state-machine work (alarm, settle RPC) so two flush turns never overlap. */
  private exclusive<T>(fn: () => Promise<T>): Promise<T> {
    const p = this.chain.then(fn, fn);
    this.chain = p.catch(() => undefined);
    return p;
  }

  // ── events ───────────────────────────────────────────
  private sockets(): { ws: WebSocket; att: Attachment }[] {
    return this.ctx.getWebSockets().map((ws) => ({ ws, att: ws.deserializeAttachment() as Attachment }));
  }

  private push(type: string, data: unknown, audience: Audience): void {
    const ts = clockNow();
    const seq = this.store.next('seq');
    this.store.appendEvent(seq, type, audience, data, ts, POLICY.LIVE_EVENT_BUFFER);
    const msg = JSON.stringify({ v: 1, type, seq, ts, data });
    for (const { ws, att } of this.sockets()) if (this.canSee(att, audience)) this.send(ws, msg);
  }

  private canSee(att: Attachment, audience: string): boolean {
    if (audience === 'all') return true;
    if (audience === 'staff') return att.staff;
    if (audience === 'projector') return att.staff && att.view === 'projector';
    return audience === `user:${att.uid}`;
  }

  private send(ws: WebSocket, msg: string): void {
    try {
      ws.send(msg);
    } catch {
      // socket already closing
    }
  }

  // ── attendance: open / close ─────────────────────────
  async openAttendance(
    input: OpenAttendanceInput,
  ): Promise<RpcResult<{ phase: string; opened_at: number; on_time_until: number; closes_at: number }>> {
    this.bindCourse(input.courseId);
    const existing = this.store.unit(input.attendanceId);
    if (existing !== null) {
      const c = cfgOf(existing);
      return existing.phase === 'open'
        ? ok({ phase: 'open', opened_at: existing.opened_at, on_time_until: c.on_time_until, closes_at: c.closes_at })
        : fail('attendance.errClosed');
    }
    // Every unit is an attendance sheet until activities arrive (M3); then this filters by kind.
    if (this.store.units().some((u) => LIVE_KINDS.includes(u.phase))) return fail('attendance.errAnotherOpen');

    const t = clockNow();
    const onTimeUntil = t + input.onTimeMin * 60_000;
    const closesAt = Math.min(onTimeUntil + input.lateMin * 60_000, t + POLICY.ATT_WINDOW_MAX_MIN * 60_000);
    const config: AttendanceConfig = {
      course_id: input.courseId,
      title: input.title,
      mode: input.mode,
      on_time_until: onTimeUntil,
      closes_at: closesAt,
      record_late: input.recordLate,
      code_required: input.codeRequired,
      center: input.center,
      radius_m: input.radiusM,
      roster_count: input.rosterCount,
    };
    // 1) DO first …
    this.store.insertUnit({
      unit_id: input.attendanceId,
      kind: 'attendance',
      run_no: 1,
      phase: 'open',
      opened_at: t,
      ends_at: closesAt,
      hard_close_at: t + POLICY.ATT_WINDOW_MAX_MIN * 60_000, // the attendance hard cap is ATT_WINDOW_MAX (SDD §10.3.2)
      effective_end_at: null,
      close_reason: null,
      sealed_at: null,
      sealed_count: null,
      sealed_rev_sum: null,
      flush_step: null,
      flush_cursor: 0,
      flush_attempts: 0,
      next_retry_at: null,
      purge_after: null,
      phase_changed_at: t,
      config_json: JSON.stringify(config),
    });
    // 2) … then D1; on failure undo the local open (SDD §10.3.6).
    try {
      const res = await openStmt(this.db, input.attendanceId, {
        openedAt: t,
        closesAt,
        radiusM: input.radiusM,
        center: input.center,
        classSessionId: input.classSessionId,
      }).run();
      if (res.meta.changes !== 1) {
        this.store.deleteUnit(input.attendanceId);
        return fail('attendance.errNotOpenable');
      }
    } catch (e) {
      this.store.deleteUnit(input.attendanceId);
      if (String(e).includes('UNIQUE')) return fail('attendance.errAnotherOpen');
      log('error', { msg: 'live.open_d1_failed', unit: input.attendanceId, err: String(e) });
      return fail('common.errUnavailable');
    }
    this.push(
      'attendance.opened',
      {
        attendance_id: input.attendanceId,
        title: input.title,
        mode: input.mode,
        opened_at: t,
        on_time_until: onTimeUntil,
        closes_at: closesAt,
        code_required: input.codeRequired,
      },
      'all',
    );
    await this.scheduleAlarm();
    return ok({ phase: 'open', opened_at: t, on_time_until: onTimeUntil, closes_at: closesAt });
  }

  async closeAttendance(input: {
    courseId: string;
    attendanceId: string;
    reason: CloseReason;
  }): Promise<RpcResult<{ status: string; closed_at: number | null }>> {
    this.bindCourse(input.courseId);
    const unit = this.store.unit(input.attendanceId) ?? (await this.adopt(input.attendanceId));
    if (unit === null) return fail('common.errNotFound');
    if (unit.phase === 'open') this.beginClose(unit, input.reason, clockNow());
    await this.evaluate();
    const u = this.store.unit(input.attendanceId);
    return ok({ status: u?.phase ?? 'closed', closed_at: u?.effective_end_at ?? unit.effective_end_at });
  }

  private beginClose(u: UnitRow, reason: CloseReason, effectiveEnd: number): void {
    const t = clockNow();
    this.ctx.storage.transactionSync(() => {
      this.store.patchUnit(u.unit_id, { phase: 'closing', effective_end_at: effectiveEnd, close_reason: reason, phase_changed_at: t });
      this.store.enqueueOutbox(u.unit_id, u.kind, 'closing', ['open'], { close_reason: reason }, t);
    });
    this.push('attendance.closed', { attendance_id: u.unit_id, closed_at: effectiveEnd, reason }, 'all');
  }

  /** Seal the data set at effective_end + grace; no write is accepted afterwards (SDD §10.3.3). */
  private seal(u: UnitRow): void {
    const t = clockNow();
    const totals = this.store.checkinTotals(u.unit_id);
    this.ctx.storage.transactionSync(() => {
      this.store.patchUnit(u.unit_id, {
        phase: 'flushing',
        sealed_at: t,
        sealed_count: totals.count,
        sealed_rev_sum: totals.revSum,
        flush_step: 'records',
        flush_cursor: 0,
        flush_attempts: 0,
        next_retry_at: t + flushJitter(),
        phase_changed_at: t,
      });
      this.store.enqueueOutbox(u.unit_id, u.kind, 'flushing', ['open', 'closing'], {}, t);
    });
  }

  // ── attendance: writes ───────────────────────────────
  checkIn(input: CheckInInput): RpcResult<CheckInResult> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const prior = this.store.idem(input.actor.userId, input.idemKey);
    if (prior !== null) {
      if (prior.hash !== input.bodyHash || prior.unit_id !== input.attendanceId) return fail('common.errIdempotencyMismatch');
      return ok({ ...(JSON.parse(prior.response_json) as CheckInResult), replayed: true });
    }
    const unit = this.store.unit(input.attendanceId);
    if (unit === null) return fail('attendance.errClosed');
    const existing = this.store.checkin(input.attendanceId, input.actor.userId);
    let result: CheckInResult;
    if (existing !== null && existing.source !== 'system') {
      // Already checked in (or set by staff): report the current state, change nothing.
      if (!['open', 'closing'].includes(unit.phase)) return fail('attendance.errClosed');
      result = { status: existing.status, checked_in_at: existing.checked_in_at, gps_flag: existing.gps_flag, replayed: false };
      this.store.putIdem(input.actor.userId, input.idemKey, input.attendanceId, input.bodyHash, result, t + POLICY.IDEMPOTENCY_TTL);
      return ok(result);
    }
    const verdict = judgeCheckIn({ phase: unit.phase, now: t, effectiveEndAt: unit.effective_end_at, config: cfgOf(unit), geo: input.geo });
    if (!verdict.ok) return fail(verdict.code);
    result = { status: verdict.status, checked_in_at: t, gps_flag: verdict.gps_flag, replayed: false };
    this.ctx.storage.transactionSync(() => {
      this.store.upsertCheckin({
        attendance_id: input.attendanceId,
        user_id: input.actor.userId,
        lseq: this.store.next('lseq'),
        status: verdict.status,
        leave_type: null,
        checked_in_at: t,
        source: 'self',
        lat: input.geo?.lat ?? null,
        lng: input.geo?.lng ?? null,
        accuracy_m: input.geo?.accuracy_m ?? null,
        distance_m: verdict.distance_m,
        gps_flag: verdict.gps_flag,
        device_id: input.deviceId,
        updated_by: input.actor.userId,
        updated_at: t,
        rev: (existing?.rev ?? 0) + 1,
      });
      this.store.putIdem(input.actor.userId, input.idemKey, input.attendanceId, input.bodyHash, result, t + POLICY.IDEMPOTENCY_TTL);
    });
    this.pushAttendanceUpdate(input.attendanceId, { user_id: input.actor.userId, status: verdict.status, gps_flag: verdict.gps_flag });
    return ok(result);
  }

  overrideAttendance(input: OverrideInput): RpcResult<LiveRecord> {
    this.bindCourse(input.courseId);
    const unit = this.store.unit(input.attendanceId);
    if (unit === null) return fail('attendance.errSettling');
    if (unit.phase !== 'open') return fail('attendance.errSettling');
    const t = clockNow();
    const existing = this.store.checkin(input.attendanceId, input.userId);
    const currentRev = existing?.rev ?? 0;
    if (currentRev !== input.expectedRev) return fail('common.errConflict', { current_rev: currentRev });
    const status = input.status ?? existing?.status ?? 'absent';
    const row: CheckinRow = {
      attendance_id: input.attendanceId,
      user_id: input.userId,
      lseq: 0,
      status,
      leave_type: status === 'leave' ? (input.leaveType ?? existing?.leave_type ?? null) : null,
      checked_in_at: existing?.checked_in_at ?? (status === 'on_time' || status === 'late' ? t : null),
      source: 'staff',
      lat: existing?.lat ?? null,
      lng: existing?.lng ?? null,
      accuracy_m: existing?.accuracy_m ?? null,
      distance_m: existing?.distance_m ?? null,
      gps_flag: input.gpsFlag ?? existing?.gps_flag ?? 'none',
      device_id: existing?.device_id ?? null,
      updated_by: input.actor.userId,
      updated_at: t,
      rev: currentRev + 1,
    };
    this.ctx.storage.transactionSync(() => {
      row.lseq = this.store.next('lseq');
      this.store.upsertCheckin(row);
    });
    this.pushAttendanceUpdate(input.attendanceId, { user_id: input.userId, status: row.status, gps_flag: row.gps_flag });
    return ok(toLive(row));
  }

  private pushAttendanceUpdate(attendanceId: string, changed: { user_id: string; status: string; gps_flag: string }): void {
    const unit = this.store.unit(attendanceId);
    if (unit === null) return;
    this.push('attendance.updated', { attendance_id: attendanceId, counts: this.counts(unit), changed }, 'staff');
  }

  private counts(u: UnitRow): Record<string, number> {
    const c = this.store.statusCounts(u.unit_id);
    const present = (c.on_time ?? 0) + (c.late ?? 0) + (c.leave ?? 0);
    return {
      on_time: c.on_time ?? 0,
      late: c.late ?? 0,
      leave: c.leave ?? 0,
      absent: Math.max(0, cfgOf(u).roster_count - present),
      out_of_range: c.out_of_range ?? 0,
      roster: cfgOf(u).roster_count,
    };
  }

  // ── reads ────────────────────────────────────────────
  readAttendance(input: { courseId: string; attendanceId: string; userIds?: string[] }): RpcResult<ReadAttendanceResult> {
    this.bindCourse(input.courseId);
    const unit = this.store.unit(input.attendanceId);
    if (unit === null) return ok({ gone: true });
    return ok({
      gone: false,
      phase: unit.phase,
      records: this.store.checkins(input.attendanceId, input.userIds).map(toLive),
      counts: this.counts(unit),
    });
  }

  snapshot(actor: Actor): RpcResult<Snapshot> {
    const staff = isStaffRole(actor.courseRole);
    const attendance = this.store
      .units()
      .filter((u) => u.phase !== 'closed')
      .map((u): SnapshotAttendance => {
        const c = cfgOf(u);
        const mine = staff ? undefined : this.store.checkin(u.unit_id, actor.userId);
        return {
          attendance_id: u.unit_id,
          phase: u.phase,
          title: c.title,
          mode: c.mode,
          opened_at: u.opened_at,
          on_time_until: c.on_time_until,
          closes_at: c.closes_at,
          code_required: c.code_required,
          ...(staff
            ? { counts: this.counts(u) }
            : { mine: mine ? { status: mine.status, checked_in_at: mine.checked_in_at, gps_flag: mine.gps_flag } : null }),
        };
      });
    return ok({ server_now: clockNow(), attendance });
  }

  // ── state machine ────────────────────────────────────
  /** Re-evaluate every unit (sweeper entry point; SDD §10.3.6). Adopts `unitId` from D1 if unknown here. */
  async settle(input: { courseId: string; unitId?: string }): Promise<RpcResult<{ units: { unit_id: string; phase: string }[] }>> {
    this.bindCourse(input.courseId);
    if (input.unitId !== undefined && this.store.unit(input.unitId) === null) await this.adopt(input.unitId);
    await this.evaluate();
    return ok({ units: this.store.units().map((u) => ({ unit_id: u.unit_id, phase: u.phase })) });
  }

  override async alarm(): Promise<void> {
    await this.evaluate();
  }

  private evaluate(): Promise<void> {
    return this.exclusive(async () => {
      const t = clockNow();
      this.store.expireIdem(t);
      for (const initial of this.store.units()) {
        let u: UnitRow | null = initial;
        if (u.phase === 'open') {
          const deadline = Math.min(u.ends_at ?? Number.POSITIVE_INFINITY, u.hard_close_at);
          if (t >= deadline) this.beginClose(u, u.ends_at !== null && u.ends_at <= u.hard_close_at ? 'timer' : 'hard_cap', deadline);
          u = this.store.unit(u.unit_id);
        }
        if (u?.phase === 'closing' && u.effective_end_at !== null && t >= u.effective_end_at + POLICY.LIVE_SUBMIT_GRACE_MS) {
          this.seal(u);
          u = this.store.unit(u.unit_id);
        }
        if (u && (u.phase === 'flushing' || u.phase === 'flush_failed') && (u.next_retry_at ?? 0) <= t) {
          await this.flushTurn(u);
          u = this.store.unit(u.unit_id);
        }
        if (u?.phase === 'closed' && u.purge_after !== null && t >= u.purge_after) this.store.deleteUnit(u.unit_id);
      }
      await this.pushCodes(t);
      await this.processOutbox(t);
      this.expireSockets(t);
      await this.scheduleAlarm();
    });
  }

  private async flushTurn(u: UnitRow): Promise<void> {
    const t = clockNow();
    try {
      if (u.flush_step === 'records') {
        const maxRows = POLICY.LIVE_FLUSH_CHUNK_ROWS * POLICY.LIVE_FLUSH_CHUNKS_PER_TURN;
        const rows = this.store.checkinsAfter(u.unit_id, u.flush_cursor, maxRows + 1);
        const chunks = chunkRows(rows.slice(0, maxRows)).slice(0, POLICY.LIVE_FLUSH_CHUNKS_PER_TURN);
        const processed = chunks.flat();
        if (processed.length > 0) await this.db.batch(chunks.map((c) => flushChunkStmt(this.db, u.unit_id, c)));
        const last = processed.at(-1);
        const more = rows.length > processed.length;
        this.store.patchUnit(u.unit_id, {
          flush_cursor: last?.lseq ?? u.flush_cursor,
          flush_step: more ? 'records' : 'verify',
          flush_attempts: 0,
          next_retry_at: t,
        });
        return;
      }
      // verify
      const [verified] = await this.db.batch(verifyStmts(this.db, u, this.courseId(), t));
      if ((verified?.meta.changes ?? 0) === 1) {
        this.markClosed(u, t);
        return;
      }
      const row = await d1Status(this.db, u.unit_id);
      if (row?.status === 'closed' && row.flushed_at !== null) {
        // verified earlier; the DO restarted before recording it
        this.markClosed(u, t);
        return;
      }
      log('error', { msg: 'live.flushMismatch', unit: u.unit_id, sealed_count: u.sealed_count, d1_status: row?.status ?? null });
      this.store.patchUnit(u.unit_id, { flush_step: 'records', flush_cursor: 0 });
      throw new Error('flush verification mismatch');
    } catch (e) {
      const attempts = u.flush_attempts + 1;
      this.store.patchUnit(u.unit_id, { flush_attempts: attempts, next_retry_at: t + backoffDelay(attempts) });
      log('warn', { msg: 'live.flush_retry', unit: u.unit_id, attempts, err: e instanceof Error ? e.message : String(e) });
      const cur = this.store.unit(u.unit_id);
      if (cur?.phase === 'flushing' && cur.sealed_at !== null && t - cur.sealed_at > POLICY.LIVE_FLUSH_FAILED_AFTER) {
        this.ctx.storage.transactionSync(() => {
          this.store.patchUnit(u.unit_id, { phase: 'flush_failed', phase_changed_at: t });
          this.store.enqueueOutbox(u.unit_id, u.kind, 'flush_failed', ['closing', 'flushing'], {}, t);
        });
        log('error', { msg: 'live.flush_failed', unit: u.unit_id, attempts });
        this.push('attendance.settle_delayed', { attendance_id: u.unit_id, attempts }, 'staff');
      }
    }
  }

  private markClosed(u: UnitRow, t: number): void {
    this.ctx.storage.transactionSync(() => {
      this.store.patchUnit(u.unit_id, {
        phase: 'closed',
        flush_step: null,
        next_retry_at: null,
        purge_after: t + POLICY.LIVE_PURGE_AFTER,
        phase_changed_at: t,
      });
      // `closed` was written by the verify statement; pending transitions are moot now.
      for (const o of this.store.outbox()) if (o.unit_id === u.unit_id) this.store.deleteOutbox(o.id);
    });
    this.push('attendance.settled', { attendance_id: u.unit_id, record_count: u.sealed_count ?? 0 }, 'staff');
  }

  private async processOutbox(t: number): Promise<void> {
    for (const o of this.store.outbox()) {
      if (o.next_at > t) continue;
      try {
        const res = await statusStmt(
          this.db,
          o.unit_id,
          o.target,
          JSON.parse(o.allowed_from) as string[],
          JSON.parse(o.fields_json) as Record<string, unknown>,
          t,
        ).run();
        if (res.meta.changes === 1) {
          this.store.deleteOutbox(o.id);
          continue;
        }
        const row = await d1Status(this.db, o.unit_id);
        if (row === null || statusRank(row.status) >= statusRank(o.target)) {
          this.store.deleteOutbox(o.id);
          continue;
        }
        throw new Error(`d1 status ${row.status} not in ${o.allowed_from}`);
      } catch (e) {
        const attempts = o.attempts + 1;
        this.store.deferOutbox(o.id, attempts, t + backoffDelay(attempts));
        log('warn', {
          msg: 'live.outbox_retry',
          unit: o.unit_id,
          target: o.target,
          attempts,
          err: e instanceof Error ? e.message : String(e),
        });
      }
    }
  }

  /** D1 says the unit is live but this DO has no local copy (storage loss): adopt it so it can converge. */
  private async adopt(unitId: string): Promise<UnitRow | null> {
    const row = await this.db
      .prepare(`SELECT * FROM attendance_sessions WHERE id = ? AND course_id = ?`)
      .bind(unitId, this.courseId())
      .first<{
        id: string;
        status: string;
        title: string;
        mode: 'quick' | 'gps';
        opened_at: number | null;
        closes_at: number | null;
        on_time_min: number;
        record_late: number;
        code_required: number;
        center_lat: number | null;
        center_lng: number | null;
        center_accuracy_m: number | null;
        radius_m: number;
        close_reason: string | null;
      }>();
    if (row === null || !LIVE_KINDS.includes(row.status) || row.opened_at === null) return null;
    const t = clockNow();
    const closesAt = row.closes_at ?? t;
    const config: AttendanceConfig = {
      course_id: this.courseId(),
      title: row.title,
      mode: row.mode,
      on_time_until: row.opened_at + row.on_time_min * 60_000,
      closes_at: closesAt,
      record_late: row.record_late === 1,
      code_required: row.code_required === 1,
      center:
        row.center_lat !== null && row.center_lng !== null
          ? { lat: row.center_lat, lng: row.center_lng, accuracy_m: row.center_accuracy_m ?? 0 }
          : null,
      radius_m: row.radius_m,
      roster_count: 0,
    };
    const unit: UnitRow = {
      unit_id: unitId,
      kind: 'attendance',
      run_no: 1,
      phase: row.status === 'open' ? 'open' : 'closing',
      opened_at: row.opened_at,
      ends_at: closesAt,
      hard_close_at: row.opened_at + POLICY.ATT_WINDOW_MAX_MIN * 60_000,
      effective_end_at: row.status === 'open' ? null : Math.min(t, closesAt),
      close_reason: row.status === 'open' ? null : (row.close_reason ?? 'hard_cap'),
      sealed_at: null,
      sealed_count: null,
      sealed_rev_sum: null,
      flush_step: null,
      flush_cursor: 0,
      flush_attempts: 0,
      next_retry_at: null,
      purge_after: null,
      phase_changed_at: t,
      config_json: JSON.stringify(config),
    };
    this.store.insertUnit(unit);
    log('error', { msg: 'live.orphanUnit', unit: unitId, d1_status: row.status });
    return unit;
  }

  private async pushCodes(t: number): Promise<void> {
    const projectors = this.sockets().some(({ att }) => att.staff && att.view === 'projector');
    if (!projectors) return;
    for (const u of this.store.units()) {
      if (u.phase !== 'open' || !cfgOf(u).code_required) continue;
      const step = String(codeStep(t));
      if (this.store.meta(`code_step:${u.unit_id}`) === step) continue;
      this.store.setMeta(`code_step:${u.unit_id}`, step);
      this.push(
        'attendance.code',
        {
          attendance_id: u.unit_id,
          code: await attendCode(this.env.SECRET_KEY, u.unit_id, codeStep(t)),
          expires_in_ms: codeExpiresInMs(t),
        },
        'projector',
      );
    }
  }

  private async scheduleAlarm(): Promise<void> {
    const t = clockNow();
    const candidates: number[] = [];
    let codeUnits = false;
    for (const u of this.store.units()) {
      if (u.phase === 'open') {
        candidates.push(Math.min(u.ends_at ?? Number.POSITIVE_INFINITY, u.hard_close_at));
        if (cfgOf(u).code_required) codeUnits = true;
      } else if (u.phase === 'closing' && u.effective_end_at !== null) candidates.push(u.effective_end_at + POLICY.LIVE_SUBMIT_GRACE_MS);
      else if ((u.phase === 'flushing' || u.phase === 'flush_failed') && u.next_retry_at !== null) candidates.push(u.next_retry_at);
      else if (u.phase === 'closed' && u.purge_after !== null) candidates.push(u.purge_after);
    }
    for (const o of this.store.outbox()) candidates.push(o.next_at);
    const socks = this.sockets();
    for (const { att } of socks) candidates.push(att.expiresAt);
    if (codeUnits && socks.some(({ att }) => att.view === 'projector')) candidates.push((codeStep(t) + 1) * POLICY.ATT_CODE_STEP);
    const next = Math.min(...candidates.filter((c) => Number.isFinite(c)));
    if (Number.isFinite(next)) await this.ctx.storage.setAlarm(Math.max(next, t));
    else await this.ctx.storage.deleteAlarm();
  }

  // ── roster / admin ───────────────────────────────────
  rosterChanged(input: { courseId: string }): RpcResult<null> {
    this.bindCourse(input.courseId);
    this.push('roster.changed', {}, 'staff');
    return ok(null);
  }

  kick(input: { userId: string; code: 4003 | 4010 }): RpcResult<number> {
    let n = 0;
    for (const { ws, att } of this.sockets()) {
      if (att.uid === input.userId) {
        ws.close(input.code, input.code === CLOSE.COURSE_ENDED ? 'course ended' : 'forbidden');
        n++;
      }
    }
    return ok(n);
  }

  // ── WebSocket ────────────────────────────────────────
  /** Upgrade forwarded by the Worker after ticket + Origin + membership checks. Identity comes from the Worker. */
  override async fetch(request: Request): Promise<Response> {
    if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') return new Response(null, { status: 426 });
    const actor = JSON.parse(request.headers.get('X-UniCou-Actor') ?? 'null') as Actor | null;
    const courseId = request.headers.get('X-UniCou-Course');
    if (actor === null || courseId === null) return new Response(null, { status: 400 });
    this.bindCourse(courseId);
    const pair = new WebSocketPair();
    const [client, server] = [pair[0], pair[1]];
    const staff = isStaffRole(actor.courseRole);
    const t = clockNow();
    this.ctx.acceptWebSocket(server, [staff ? 'role:staff' : 'role:student', `user:${actor.userId}`]);
    const att: Attachment = {
      uid: actor.userId,
      staff,
      name: actor.displayName,
      device: null,
      connectedAt: t,
      expiresAt: t + POLICY.LIVE_CONN_MAX_AGE,
      view: staff ? 'console' : 'student',
      rate: { start: t, count: 0 },
    };
    server.serializeAttachment(att);
    await this.scheduleAlarm();
    return new Response(null, { status: 101, webSocket: client, headers: { 'Sec-WebSocket-Protocol': SUBPROTOCOL } });
  }

  override async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    const t = clockNow();
    const att = ws.deserializeAttachment() as Attachment;
    if (t >= att.expiresAt) {
      ws.close(CLOSE.EXPIRED, 'expired');
      return;
    }
    const rate = wsAllow(att.rate, t);
    att.rate = rate.state;
    if (!rate.allowed) {
      ws.close(CLOSE.RATE, 'rate limited');
      return;
    }
    let msg: { type?: unknown; data?: Record<string, unknown> };
    try {
      msg = JSON.parse(typeof message === 'string' ? message : new TextDecoder().decode(message)) as typeof msg;
    } catch {
      ws.serializeAttachment(att);
      this.send(ws, JSON.stringify({ v: 1, type: 'error', seq: 0, ts: t, data: { code: 'live.errBadMessage' } }));
      return;
    }
    const data = msg.data ?? {};
    switch (msg.type) {
      case 'hello': {
        const device = typeof data.device_id === 'string' ? data.device_id.slice(0, 64) : null;
        if (device !== null) {
          for (const other of this.sockets())
            if (other.ws !== ws && other.att.uid === att.uid && other.att.device === device) other.ws.close(CLOSE.REPLACED, 'replaced');
        }
        att.device = device;
        ws.serializeAttachment(att);
        this.resume(ws, att, typeof data.last_seq === 'number' ? data.last_seq : null);
        return;
      }
      case 'view': {
        if (att.staff && (data.mode === 'console' || data.mode === 'projector')) {
          att.view = data.mode;
          ws.serializeAttachment(att);
          if (att.view === 'projector') await this.sendCurrentCodes(ws, t);
          await this.scheduleAlarm();
        } else ws.serializeAttachment(att);
        return;
      }
      default:
        ws.serializeAttachment(att);
        this.send(ws, JSON.stringify({ v: 1, type: 'error', seq: 0, ts: t, data: { code: 'live.errBadMessage' } }));
    }
  }

  /** Replay missed events if the buffer still covers last_seq, else send a snapshot (SDD §10.8). */
  private resume(ws: WebSocket, att: Attachment, lastSeq: number | null): void {
    const current = Number(this.store.meta('seq') ?? '0');
    const oldest = this.store.oldestEventSeq();
    const t = clockNow();
    if (lastSeq !== null && lastSeq <= current && (lastSeq === current || (oldest !== null && oldest <= lastSeq + 1))) {
      for (const e of this.store.eventsAfter(lastSeq)) {
        if (this.canSee(att, e.audience))
          this.send(ws, JSON.stringify({ v: 1, type: e.type, seq: e.seq, ts: e.ts, data: JSON.parse(e.data_json) as unknown }));
      }
      return;
    }
    const snap = this.snapshot({ userId: att.uid, courseRole: att.staff ? 'ta' : 'student', displayName: att.name });
    this.send(ws, JSON.stringify({ v: 1, type: 'snapshot', seq: current, ts: t, data: snap.ok ? snap.value : {} }));
  }

  private async sendCurrentCodes(ws: WebSocket, t: number): Promise<void> {
    for (const u of this.store.units()) {
      if (u.phase !== 'open' || !cfgOf(u).code_required) continue;
      const data = {
        attendance_id: u.unit_id,
        code: await attendCode(this.env.SECRET_KEY, u.unit_id, codeStep(t)),
        expires_in_ms: codeExpiresInMs(t),
      };
      this.send(ws, JSON.stringify({ v: 1, type: 'attendance.code', seq: 0, ts: t, data }));
    }
  }

  private expireSockets(t: number): void {
    for (const { ws, att } of this.sockets()) if (t >= att.expiresAt) ws.close(CLOSE.EXPIRED, 'expired');
  }

  override webSocketClose(): void {
    // Hibernation API: nothing to clean up; attachments go away with the socket.
  }
}

/** DO name for a course (SDD §10.1). */
export const liveObjectName = (courseId: string) => `course:${courseId}`;

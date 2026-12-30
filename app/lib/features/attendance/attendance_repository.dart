import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';
import 'attendance_models.dart';

/// Teacher's position as the GPS circle center (D-03).
class GeoPoint {
  const GeoPoint({required this.lat, required this.lng, required this.accuracyM});
  final double lat;
  final double lng;
  final double accuracyM;
  Map<String, Object> toJson() => {'lat': lat, 'lng': lng, 'accuracy_m': accuracyM};
}

/// A record a bulk mark changed, with the version it left.
typedef MarkedRecord = ({String userId, int rev});

class AttendanceRepository {
  AttendanceRepository(this._api);
  final ApiClient _api;

  /// The history, newest first, with the scheduled sheets of the next day only; [upcoming] = every sheet still to open,
  /// the next one first.
  Future<Page<AttendanceSheet>> list(String cid, {String? cursor, bool upcoming = false}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/attendance',
      queryParameters: {'view': upcoming ? 'upcoming' : 'recent', 'limit': 30, 'cursor': ?cursor},
    );
    return Page.fromJson(res.data!, AttendanceSheet.fromJson);
  });

  /// quick / gps open immediately; manual is created `closed` for marking by hand (SDD §11.2).
  /// [idempotencyKey]: the form's key (D30), reused on a manual retry so it cannot create twice.
  Future<AttendanceSheet> create(
    String cid, {
    required String mode,
    required int onTimeMin,
    required int lateMin,
    bool recordLate = true,
    bool codeRequired = false,
    int? radiusM,
    GeoPoint? center,
    bool showOnHome = true,
    String? idempotencyKey,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/attendance',
      data: {
        'mode': mode,
        'on_time_min': onTimeMin,
        'late_min': lateMin,
        'record_late': recordLate,
        'code_required': codeRequired,
        'radius_m': ?radiusM,
        'center': ?center?.toJson(),
        'show_on_home': showOnHome,
      },
      options: idem.idempotentCreateOptions(idempotencyKey),
    );
    return AttendanceSheet.fromJson(res.data!);
  });

  Future<AttendanceSheet> get(String atid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/attendance/$atid');
    return AttendanceSheet.fromJson(res.data!);
  });

  /// Whether students see the sheet on their Home page; works in any status, also while open (SDD §22.10).
  Future<AttendanceSheet> setShowOnHome(String atid, bool value) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>('/attendance/$atid', data: {'show_on_home': value});
    return AttendanceSheet.fromJson(res.data!);
  });

  /// Starts a scheduled sheet by hand (SDD §22.17); a GPS one uses the centre saved with its schedule. One that is open already
  /// answers as it is.
  Future<AttendanceSheet> open(String atid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/attendance/$atid/open', data: const <String, Object?>{});
    return AttendanceSheet.fromJson(res.data!);
  });

  Future<Map<String, dynamic>> close(String atid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/attendance/$atid/close', data: const <String, Object?>{});
    return res.data!;
  });

  Future<void> delete(String atid) => apiCall(() => _api.dio.delete<void>('/attendance/$atid'));

  Future<RecordsPage> records(String atid, {String? cursor}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/attendance/$atid/records', queryParameters: {'limit': 100, 'cursor': ?cursor});
    final d = res.data!;
    return RecordsPage(
      items: [for (final r in d['results'] as List<dynamic>) AttendanceRecord.fromJson(Map<String, dynamic>.from(r as Map))],
      nextCursor: d['next_cursor'] as String?,
      phase: d['phase'] as String? ?? 'closed',
      counts: d['counts'] is Map ? {for (final e in (d['counts'] as Map).entries) '${e.key}': (e.value as num).toInt()} : null,
    );
  });

  /// Staff override (T-ATT-02/05/08). Settling sheets answer 409 `attendance.errSettling`.
  Future<Map<String, dynamic>> patchRecord(
    String atid,
    String uid, {
    required int rev,
    String? status,
    String? leaveType,
    bool confirmGps = false,
  }) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/attendance/$atid/records/$uid',
      data: {'rev': rev, 'status': ?status, 'leave_type': ?leaveType, if (confirmGps) 'gps_flag': 'confirmed'},
    );
    return res.data!;
  });

  /// On time for everybody whose absence nobody has touched; closed sheets only. Answers the rows it changed, for [undoBulk].
  Future<List<MarkedRecord>> markRestOnTime(String atid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/attendance/$atid/records:bulk', data: const {'status': 'on_time'});
    return [
      for (final r in res.data!['changed'] as List<dynamic>) (userId: (r as Map)['user_id'] as String, rev: (r['rev'] as num).toInt()),
    ];
  });

  /// Takes [markRestOnTime] back for the rows nobody has changed since; answers how many.
  Future<int> undoBulk(String atid, List<MarkedRecord> changed) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/attendance/$atid/records:bulk-undo',
      data: {
        'records': [
          for (final r in changed) {'user_id': r.userId, 'rev': r.rev},
        ],
      },
    );
    return (res.data!['reverted'] as num).toInt();
  });

  /// S-ATT-01/02. [idempotencyKey] is generated once per attempt and reused on every retry (SDD §16.8).
  Future<CheckInResult> checkIn(
    String atid, {
    required String idempotencyKey,
    required String deviceId,
    GeoPoint? position,
    String? code,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/attendance/$atid/check-in',
      data: {
        if (position != null) ...{'lat': position.lat, 'lng': position.lng, 'accuracy_m': position.accuracyM},
        'code': ?code,
        'device_id': deviceId,
      },
      options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
    );
    return CheckInResult.fromJson(res.data!);
  });

  /// Projector codes (A-04, SDD §10.11): the current code and the next few, with the server clock. [sentAt] and the
  /// arrival time give the round trip, whose midpoint pins the server clock without relying on the socket.
  Future<AttendanceCodeBatch> code(String atid) => apiCall(() async {
    final sentAt = DateTime.now().millisecondsSinceEpoch;
    final res = await _api.dio.get<Map<String, dynamic>>('/attendance/$atid/code');
    return AttendanceCodeBatch.fromJson(res.data!, sentAt: sentAt, receivedAt: DateTime.now().millisecondsSinceEpoch);
  });

  Future<AttendanceSummary> summary(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/attendance/summary');
    final d = res.data!;
    return AttendanceSummary(
      closedSessions: (d['closed_sessions'] as num?)?.toInt() ?? 0,
      rows: [for (final r in d['results'] as List<dynamic>) SummaryRow.fromJson(Map<String, dynamic>.from(r as Map))],
    );
  });

  /// The whole class by every closed sheet.
  Future<AttendanceMatrix> matrix(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/attendance/matrix');
    return AttendanceMatrix.fromJson(res.data!);
  });

  /// T-ATT-07: UTF-8 (BOM) CSV, one column per closed sheet.
  Future<Uint8List> exportCsv(String cid) => apiCall(() async {
    final res = await _api.dio.get<List<int>>('/courses/$cid/attendance/export', options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(res.data ?? utf8.encode(''));
  });
}

/// One code of a projector batch: shown from [startsAt] to [endsAt] (server ms).
class AttendanceCodeSlot {
  const AttendanceCodeSlot({required this.code, required this.startsAt, required this.endsAt});
  final String code;
  final int startsAt;
  final int endsAt;
}

/// `GET /attendance/{id}/code` (SDD §10.11). [offsetMs] = server clock − this device's clock, from the round trip's
/// midpoint (good to half the round trip; the server takes the next code a second early and the last one five
/// seconds late, so that is enough).
class AttendanceCodeBatch {
  const AttendanceCodeBatch({required this.slots, required this.offsetMs, required this.graceMs, required this.stepMs});

  factory AttendanceCodeBatch.fromJson(Map<String, dynamic> j, {required int sentAt, required int receivedAt}) {
    final mid = sentAt + (receivedAt - sentAt) ~/ 2;
    return AttendanceCodeBatch(
      slots: [
        for (final r in j['codes'] as List<dynamic>)
          AttendanceCodeSlot(
            code: (r as Map)['code'] as String,
            startsAt: (r['starts_at'] as num).toInt(),
            endsAt: (r['ends_at'] as num).toInt(),
          ),
      ],
      offsetMs: (j['server_now'] as num).toInt() - mid,
      graceMs: (j['grace_ms'] as num).toInt(),
      stepMs: (j['step_ms'] as num).toInt(),
    );
  }

  final List<AttendanceCodeSlot> slots;
  final int offsetMs;
  final int graceMs;
  final int stepMs;

  /// The slot to show at server time [serverNow]; null once the batch has run out.
  AttendanceCodeSlot? at(int serverNow) {
    for (final s in slots) {
      if (serverNow >= s.startsAt && serverNow < s.endsAt) return s;
    }
    return null;
  }

  /// When the screen should ask for the next batch (server ms): 15 s before the last slot ends, or halfway through a
  /// short batch (the sheet closes soon).
  int get refreshAt {
    final span = slots.last.endsAt - slots.first.startsAt;
    return slots.last.endsAt - (span ~/ 2 < 15000 ? span ~/ 2 : 15000);
  }
}

/// T-ATT-09 schedule input. [weekdays] use 0 = Sunday … 6 = Saturday; dates are `YYYY-MM-DD`.
class ScheduleInput {
  const ScheduleInput({
    required this.mode,
    required this.startDate,
    required this.endDate,
    required this.weekdays,
    required this.timeOfDay,
    required this.timezone,
    required this.onTimeMin,
    required this.lateMin,
    this.recordLate = true,
    this.codeRequired = false,
    this.radiusM,
    this.center,
    this.showOnHome = true,
    this.autoOpen = false,
  });

  final String mode;
  final String startDate;
  final String endDate;
  final List<int> weekdays;
  final String timeOfDay;

  /// The course's zone (IANA name), which the days and the time are in.
  final String timezone;
  final int onTimeMin;
  final int lateMin;
  final bool recordLate;

  /// Every expanded sheet asks for the rotating code (SDD §10.11): someone projects it when the sheet opens.
  final bool codeRequired;
  final int? radiusM;
  final GeoPoint? center;
  final bool showOnHome;
  final bool autoOpen;

  Map<String, Object?> toJson() => {
    'mode': mode,
    'start_date': startDate,
    'end_date': endDate,
    'weekdays': weekdays,
    'time_of_day': timeOfDay,
    'timezone': timezone,
    'on_time_min': onTimeMin,
    'late_min': lateMin,
    'record_late': recordLate,
    'code_required': codeRequired,
    'radius_m': ?radiusM,
    'center': ?center?.toJson(),
    'show_on_home': showOnHome,
    'auto_open': autoOpen,
  };
}

/// Scheduled attendance (T-ATT-09), GPS map review (T-ATT-08) and the student's own history (S-ATT-03).
extension AttendanceExtras on AttendanceRepository {
  Future<List<AttendanceSchedule>> schedules(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/attendance-schedules');
    return [for (final r in res.data!['results'] as List<dynamic>) AttendanceSchedule.fromJson(Map<String, dynamic>.from(r as Map))];
  });

  /// [idempotencyKey]: the form's key (D30), reused on a manual retry so it cannot create twice.
  Future<AttendanceSchedule> createSchedule(String cid, ScheduleInput input, {String? idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/attendance-schedules',
      data: input.toJson(),
      options: idem.idempotentCreateOptions(idempotencyKey),
    );
    return AttendanceSchedule.fromJson(res.data!);
  });

  /// Turns automatic opening on or off (SDD §22.17).
  Future<AttendanceSchedule> setScheduleAutoOpen(String sid, {required bool autoOpen}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>('/attendance-schedules/$sid', data: {'auto_open': autoOpen});
    return AttendanceSchedule.fromJson(res.data!);
  });

  /// Cancels the schedule's sheets that have not opened yet; returns how many.
  Future<int> deleteSchedule(String sid) => apiCall(() async {
    final res = await _api.dio.delete<Map<String, dynamic>>('/attendance-schedules/$sid');
    return (res.data?['cancelled'] as num?)?.toInt() ?? 0;
  });

  Future<SheetLocations> locations(String atid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/attendance/$atid/locations');
    return SheetLocations.fromJson(res.data!);
  });

  /// S-ATT-03; 403 `courses.errHistoryDisabled` when the course turned student history off (D-19).
  Future<MyAttendance> myAttendance(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/me/attendance');
    return MyAttendance.fromJson(res.data!);
  });
}

final attendanceRepositoryProvider = Provider<AttendanceRepository>((ref) => AttendanceRepository(ref.watch(apiClientProvider)));

final myAttendanceProvider = FutureProvider.autoDispose.family<MyAttendance, String>(
  (ref, cid) => ref.watch(attendanceRepositoryProvider).myAttendance(cid),
  retry: noRetry,
);

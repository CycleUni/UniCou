import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';
import 'attendance_models.dart';

/// Teacher's position as the GPS circle centre (D-03).
class GeoPoint {
  const GeoPoint({required this.lat, required this.lng, required this.accuracyM});
  final double lat;
  final double lng;
  final double accuracyM;
  Map<String, Object> toJson() => {'lat': lat, 'lng': lng, 'accuracy_m': accuracyM};
}

class AttendanceRepository {
  AttendanceRepository(this._api);
  final ApiClient _api;

  Future<Page<AttendanceSheet>> list(String cid, {String? cursor}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/attendance', queryParameters: {'limit': 30, 'cursor': ?cursor});
    return Page.fromJson(res.data!, AttendanceSheet.fromJson);
  });

  /// quick / gps open immediately; manual is created `closed` for marking by hand (SDD §11.2).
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

  /// Projector code (A-04).
  Future<({String code, int expiresInMs})> code(String atid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/attendance/$atid/code');
    return (code: res.data!['code'] as String, expiresInMs: (res.data!['expires_in_ms'] as num).toInt());
  });

  Future<AttendanceSummary> summary(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/attendance/summary');
    final d = res.data!;
    return AttendanceSummary(
      closedSessions: (d['closed_sessions'] as num?)?.toInt() ?? 0,
      rows: [for (final r in d['results'] as List<dynamic>) SummaryRow.fromJson(Map<String, dynamic>.from(r as Map))],
    );
  });

  /// T-ATT-07: UTF-8 (BOM) CSV, one column per closed sheet.
  Future<Uint8List> exportCsv(String cid) => apiCall(() async {
    final res = await _api.dio.get<List<int>>('/courses/$cid/attendance/export', options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(res.data ?? utf8.encode(''));
  });
}

/// T-ATT-09 schedule input. [weekdays] use 0 = Sunday … 6 = Saturday; dates are `YYYY-MM-DD`.
class ScheduleInput {
  const ScheduleInput({
    required this.mode,
    required this.startDate,
    required this.endDate,
    required this.weekdays,
    required this.timeOfDay,
    required this.onTimeMin,
    required this.lateMin,
    this.recordLate = true,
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
  final int onTimeMin;
  final int lateMin;
  final bool recordLate;
  final int? radiusM;
  final GeoPoint? center;
  final bool showOnHome;
  final bool autoOpen;

  /// The time zone is left to the backend default (Asia/Taipei, the deployment's only zone).
  Map<String, Object?> toJson() => {
    'mode': mode,
    'start_date': startDate,
    'end_date': endDate,
    'weekdays': weekdays,
    'time_of_day': timeOfDay,
    'on_time_min': onTimeMin,
    'late_min': lateMin,
    'record_late': recordLate,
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

  Future<AttendanceSchedule> createSchedule(String cid, ScheduleInput input) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/attendance-schedules', data: input.toJson());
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

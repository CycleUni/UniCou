import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';

/// The teacher's last attendance choices from any course (`attendance_defaults` of `GET /me`, SDD §11.2).
AttendanceDefaults initialAttendanceDefaults(WidgetRef ref) => switch (ref.read(authStateProvider)) {
  final SignedIn me => me.attendanceDefaults,
  _ => const AttendanceDefaults(),
};

/// The server stored [value] with the request that used it (quick / GPS sheets and schedules, not manual
/// sheets); mirror it locally so the next dialog in any course starts from it without reloading `/me`.
void rememberAttendanceDefaults(WidgetRef ref, AttendanceDefaults value) {
  final me = ref.read(authStateProvider);
  if (me is SignedIn && me.attendanceDefaults != value) {
    ref.read(authStateProvider.notifier).set(me.copyWith(attendanceDefaults: value));
  }
}

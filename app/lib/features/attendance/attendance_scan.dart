import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../friends/friend_scanner.dart';

/// What a QR read on the check-in screen held (SDD §22.51.2).
sealed class AttendanceScan {
  const AttendanceScan();
}

/// The projector QR of this very sheet, with the code on the wall and when the server stops taking it.
class ScannedCode extends AttendanceScan {
  const ScannedCode(this.code, this.expiresAt);
  final String code;
  final int expiresAt;
}

/// A check-in QR, but of another sheet (another course, or an older sheet of this one).
class ScannedOtherSheet extends AttendanceScan {
  const ScannedOtherSheet();
}

/// Not a UniCou check-in QR with a code (a friend pass, a web page, a QR without the code).
class ScannedNotCheckIn extends AttendanceScan {
  const ScannedNotCheckIn();
}

/// Pure: reads [raw] against the sheet on screen. Only the link's path and query are trusted for anything, and
/// all that is taken from them is the code for this sheet: the scan never opens the link, so a look-alike site's
/// QR can at most fill in digits the server then checks.
AttendanceScan parseAttendanceScan(String raw, {required String courseId, required String sheetId, required int digits}) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) return const ScannedNotCheckIn();
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final at = segs.indexOf('courses');
  final isCheckIn = at >= 0 && segs.length == at + 4 && segs[at + 2] == 'attendance' && segs[at + 3] == 'check-in';
  if (!isCheckIn) return const ScannedNotCheckIn();
  final q = uri.queryParameters;
  if (segs[at + 1] != courseId || q['sheet'] != sheetId) return const ScannedOtherSheet();
  final code = q['code'];
  final exp = int.tryParse(q['exp'] ?? '');
  if (code == null || exp == null || !RegExp('^\\d{$digits}\$').hasMatch(code)) return const ScannedNotCheckIn();
  return ScannedCode(code, exp);
}

/// Opens the camera for the projector's QR and returns its text, or null when closed (tests override it).
final attendanceScannerProvider = Provider<FriendScanner>((ref) => _openAttendanceScanner);

Future<String?> _openAttendanceScanner(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return openQrScanner(context, title: l10n.attScanTitle, hint: l10n.attScanHint);
}

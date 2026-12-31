import '../../core/routing/routes.dart';
import '../friends/friends_repository.dart';

/// What a QR read by Home's scan button asks for (SDD §22.81).
sealed class ScanTarget {
  const ScanTarget();
}

/// A page of the app: the check-in of a roll call, joining a course, somebody's profile (with their friend pass), or a
/// shared question set.
class ScannedPage extends ScanTarget {
  const ScannedPage(this.location);
  final String location;
}

/// A friend pass that does not say whose it is.
class ScannedBarePass extends ScanTarget {
  const ScannedBarePass(this.pass);
  final String pass;
}

/// The token of a share link, as the server makes it.
final _shareToken = RegExp(r'^[0-9A-Za-z_-]{43}$');
final _id = RegExp(r'^[0-9A-Za-z_-]{1,64}$');

/// Pure: what [raw] is for, or null when it is none of UniCou's codes. The scanned link itself is never opened: only a
/// link of this [site] counts, and the page's address is built again from the few parts it needs, so another site's
/// `/@name` or a link to any other page leads nowhere.
ScanTarget? parseScan(String raw, {required Uri site}) {
  final text = raw.trim();
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  if (!uri.hasScheme) {
    return switch (parseFriendScan(text)) {
      ScannedPass(:final pass, username: null) => ScannedBarePass(pass),
      _ => null,
    };
  }
  if (!(uri.scheme == 'https' || uri.scheme == 'http') || uri.host != site.host || uri.port != site.port) return null;
  final base = [...site.pathSegments.where((s) => s.isNotEmpty)];
  final all = [...uri.pathSegments.where((s) => s.isNotEmpty)];
  if (all.length < base.length) return null;
  for (final (i, s) in base.indexed) {
    if (all[i] != s) return null;
  }
  final q = uri.queryParameters;
  switch (all.sublist(base.length)) {
    case ['courses', 'join']:
      final code = q['code'];
      return ScannedPage(Uri(path: Routes.joinCourse, queryParameters: code == null ? null : {'code': code}).toString());
    case ['courses', final course, 'attendance', 'check-in'] when _id.hasMatch(course):
      final sheet = q['sheet'];
      if (sheet == null || !_id.hasMatch(sheet)) return null;
      final code = q['code'];
      final exp = int.tryParse(q['exp'] ?? '');
      final withCode = code != null && exp != null && RegExp(r'^\d{1,12}$').hasMatch(code);
      return ScannedPage('${Routes.checkIn(course, sheet: sheet)}${withCode ? '&code=$code&exp=$exp' : ''}');
    case ['guest']:
      final code = q['code'];
      return ScannedPage(Uri(path: Routes.guest, queryParameters: code == null ? null : {'code': code}).toString());
    case ['shared-questions']:
      final token = q['key'];
      return token == null || !_shareToken.hasMatch(token) ? null : ScannedPage(Routes.sharedQuestionSet(token));
    case [final name] when name.startsWith('@'):
      return switch (parseFriendScan(text)) {
        ScannedPass(:final pass, :final username?) => ScannedPage(Routes.profile(username, pass: pass)),
        ScannedPass(:final pass) => ScannedBarePass(pass),
        ScannedProfile(:final username) => ScannedPage(Routes.profile(username)),
        null => null,
      };
    default:
      return null;
  }
}

import 'package:url_launcher/url_launcher.dart';

/// Schemes a server-provided link may open: the web, Safe Exam Browser and calendar subscriptions.
const sebLaunchSchemes = {'https', 'seb', 'sebs', 'webcal'};

/// Windows Take a Test (`ms-edu-secureassessment:`), on top of [sebLaunchSchemes].
const takeATestLaunchSchemes = {...sebLaunchSchemes, 'ms-edu-secureassessment'};

/// [url] as a [Uri] when its scheme is in [schemes]; null for anything else (`javascript:`, `file:`, `intent:`, a
/// relative or unparsable link), so a link from the server can never open an arbitrary handler.
Uri? allowedUri(String url, {Set<String> schemes = sebLaunchSchemes}) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) return null;
  return schemes.contains(uri.scheme.toLowerCase()) ? uri : null;
}

/// Opens [url] outside the App when its scheme is allowed; false when it is not (nothing is launched) or the
/// platform could not open it.
Future<bool> launchAllowed(String url, {Set<String> schemes = sebLaunchSchemes}) async {
  final uri = allowedUri(url, schemes: schemes);
  if (uri == null) return false;
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

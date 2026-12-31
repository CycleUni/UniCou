/// API URL assembly (SDD §4.3, §16.1). `API_BASE` is an origin without a path; empty means same origin.
/// Every call lives under `/api/v1` in every phase; the live socket swaps http(s) for ws(s).
library;

String apiBaseUrl(String apiBase, Uri page) {
  final origin = apiBase.isEmpty ? page.origin : apiBase.replaceAll(RegExp(r'/+$'), '');
  return '$origin/api/v1';
}

Uri liveSocketUri(String apiBase, Uri page, String courseId) {
  final http = Uri.parse(apiBase.isEmpty ? page.origin : apiBase);
  return http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws', path: '/api/v1/courses/$courseId/live/ws');
}

/// A guest's socket: nudges of one question only (GET /public/activities/{aid}/ws).
Uri guestSocketUri(String apiBase, Uri page, String activityId) {
  final http = Uri.parse(apiBase.isEmpty ? page.origin : apiBase);
  return http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws', path: '/api/v1/public/activities/$activityId/ws');
}

/// The Home page's live channel (one per user, UserLive).
Uri homeSocketUri(String apiBase, Uri page) {
  final http = Uri.parse(apiBase.isEmpty ? page.origin : apiBase);
  return http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws', path: '/api/v1/me/live/ws');
}

/// True when the App and the API are different origins (W phase) — cookies need `withCredentials`.
bool isCrossOrigin(String apiBase, Uri page) => apiBase.isNotEmpty && Uri.parse(apiBase).origin != page.origin;

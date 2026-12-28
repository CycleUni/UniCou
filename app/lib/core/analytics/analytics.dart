/// Product analytics, modelled on UniBooks' GoogleAnalyticsService + ClarityService: page views on every route
/// change, a few named events (sign-in / sign-up / joining a course / checking in / answering), and whether someone
/// is signed in and with which role, never who. Web only, and only when the build has GA_MEASUREMENT_ID or CLARITY_PROJECT_ID; native builds
/// and tests use [NoAnalytics]. Never sends tokens: paths lose their query and fragment, and ids in paths are
/// replaced by `:id`.
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/env.dart';
import 'analytics_stub.dart' if (dart.library.js_interop) 'analytics_web.dart' as platform;

abstract class Analytics {
  void pageView(String path);
  void event(String name, [Map<String, Object?> params = const {}]);

  /// Coarse tags only: no user id is sent to any analytics service.
  void setUser({required bool signedIn, String? role});

  /// The current page may show personal or course data ([isSensitivePath]):
  /// session recording stays paused (and the page masked) until this is called with false.
  void setSensitive({required bool sensitive});
}

class NoAnalytics implements Analytics {
  const NoAnalytics();
  @override
  void pageView(String path) {}
  @override
  void event(String name, [Map<String, Object?> params = const {}]) {}
  @override
  void setUser({required bool signedIn, String? role}) {}
  @override
  void setSensitive({required bool sensitive}) {}
}

final analyticsProvider = Provider<Analytics>(
  (ref) => platform.createAnalytics(
    gaMeasurementId: Env.gaMeasurementId,
    gaGatewayPath: Env.gaGatewayPath,
    clarityProjectId: Env.clarityProjectId,
  ),
);

final _uuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
final _code = RegExp(r'^[A-Za-z0-9]{6}$');

/// `/courses/0190…/live?x=1#token=abc` → `/courses/:id/live`. Join and public-play codes become `:code`,
/// and a public profile (`/@name`) becomes `/@:username`.
String redactPath(String location) {
  final path = Uri.tryParse(location)?.path ?? location.split(RegExp('[?#]')).first;
  final segments = path.split('/');
  for (var i = 0; i < segments.length; i++) {
    final s = segments[i];
    if (s.startsWith('@') || s.startsWith('%40')) {
      segments[i] = '@:username';
    } else if (_uuid.hasMatch(s)) {
      segments[i] = ':id';
    } else if (i > 0 && (segments[i - 1] == 'join' || segments[i - 1] == 'play') && _code.hasMatch(s)) {
      segments[i] = ':code';
    }
  }
  final out = segments.join('/');
  return out.isEmpty ? '/' : out;
}

/// Pages where session recording is allowed: only the splash screen, which shows nothing. The landing page,
/// timetable and course lists show course names, teachers and to-do titles, and joining a course shows a student
/// number; the app draws on a canvas, where Clarity's text masking cannot be relied on, so those are not recorded
/// either (SDD §22.46). An allow-list, so a route added later is protected by default. [path] is already redacted
/// by [redactPath].
bool isSensitivePath(String path) => path != '/';

/// Whether recording must stay off at [uri]: a page of [isSensitivePath], an address with a query (the splash screen
/// carries the page it leads to, which may be a share link), or none yet.
bool isSensitiveLocation(Uri uri) => uri.path.isEmpty || uri.hasQuery || uri.hasFragment || isSensitivePath(redactPath(uri.toString()));

typedef AnalyticsEvent = ({String name, Map<String, Object?> params});

final _checkIn = RegExp(r'^/attendance/[^/]+/check-in$');
final _answer = RegExp(r'^/activities/[^/]+/(responses|submission)$');
final _homework = RegExp(r'^/assignments/[^/]+/submission$');

/// The GA4 event a successful API call stands for (GA's recommended `login` / `sign_up` names), or null.
AnalyticsEvent? eventFor(String method, String path, int status) {
  if (method != 'POST' || status < 200 || status >= 300) return null;
  final p = path.startsWith('/api/v1') ? path.substring('/api/v1'.length) : path;
  return switch (p) {
    '/auth/login' => (name: 'login', params: {'method': 'password'}),
    '/auth/google' => status == 201 ? (name: 'sign_up', params: {'method': 'google'}) : (name: 'login', params: {'method': 'google'}),
    '/courses/join' => (name: 'join_course', params: const {}),
    _ when _checkIn.hasMatch(p) => (name: 'check_in', params: const {}),
    _ when _answer.hasMatch(p) => (name: 'submit_answer', params: const {}),
    _ when _homework.hasMatch(p) => (name: 'submit_assignment', params: const {}),
    _ => null,
  };
}

/// Turns successful API calls into analytics events (one place instead of one call per feature).
class AnalyticsInterceptor extends Interceptor {
  AnalyticsInterceptor(this._analytics);
  final Analytics _analytics;

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    final e = eventFor(response.requestOptions.method, response.requestOptions.path, response.statusCode ?? 0);
    if (e != null) _analytics.event(e.name, e.params);
    handler.next(response);
  }
}

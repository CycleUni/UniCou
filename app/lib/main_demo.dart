import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/network/take_a_test.dart';
import 'core/theme/web_fonts.dart';
import 'demo/demo_app.dart';
import 'demo/demo_exams.dart';
import 'demo/demo_page_native.dart' if (dart.library.js_interop) 'demo/demo_page_web.dart';
import 'demo/demo_welcome.dart';
import 'features/seb/seb_env_stub.dart' if (dart.library.js_interop) 'features/seb/seb_env_web.dart' as env;

/// The help centre's "立刻體驗" build (`flutter build web -t lib/main_demo.dart`): the real App against
/// an in-memory course with made-up people (lib/demo/). It never calls unicou.app's API, CycleUni's sign-in or any
/// database, sends no analytics, and forgets everything on reload. An address that names no side and no page shows the
/// welcome page, where the visitor picks one. `?lang=en` picks English; the hash picks the
/// page, e.g. `#/courses/<id>/attendance`; `?banner=0` hides the 示範模式 strip (screenshots, embeds that say so);
/// `?as=teacher|student` picks the side (the teacher's without it); `?exam=fullscreen|tat|seb` (`-en` for English) starts a student on that exam;
/// `?quit=seb` (`-en`) is where Safe Exam Browser's settings file ends.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Saved settings live in memory too: the demo shares unicou.app's origin, so the real App's localStorage
  // (pending answers, device id, dismissed cards) must stay untouched, and a reload starts over.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  LucideIcons.forceCompileTimeTreeShaking();
  final cjkFont = kIsWeb ? loadWebCjkFont() : null;
  final query = Uri.base.queryParameters;
  final start = demoStartPath(Uri.base);
  final backend = demoBackendFor(
    query,
    // Without the query and fragment.
    page: Uri.base.resolve(Uri.base.path),
    inSeb: env.inSafeExamBrowser(),
    inTakeATest: inTakeATest(),
    takeATestSecure: takeATestSecure,
  );
  final app = await demoApp(
    backend,
    query: query,
    opened: start ?? Uri.base.fragment,
    welcome: demoShowsWelcome(Uri.base),
    staticFile: _staticFile,
  );
  await cjkFont;
  if (start != null) startAt(start);
  runApp(app);
  if (kIsWeb) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(loadDeferredWebFonts()));
}

/// One of the demo's own files under its `<base href>`: the only thing it ever fetches itself.
Future<List<int>?> _staticFile(String path) async {
  try {
    final res = await Dio().getUri<List<int>>(Uri.base.removeFragment().resolve(path), options: Options(responseType: ResponseType.bytes));
    return res.data;
  } on DioException {
    return null;
  }
}

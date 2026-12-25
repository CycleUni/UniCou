import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/demo/demo_app.dart';

/// Store screenshots (tool/store_shots/shoot.sh, docs/store-listing.md): the real App on the demo course (made-up
/// people, no network), opened on one page. Which page comes from outside, so one build takes every picture:
/// iOS simulator: the file `tmp/uc_shot` in the app's data container; Android: the `route` extra of the launch intent. Both hold
/// `/page?lang=en&as=student`.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsApp.debugAllowBannerOverride = false;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  LucideIcons.forceCompileTimeTreeShaking();
  final file = File('${Directory.systemTemp.path}/uc_shot');
  final shot = Uri.parse(file.existsSync() ? file.readAsStringSync().trim() : PlatformDispatcher.instance.defaultRouteName);
  final query = {...shot.queryParameters, 'banner': '0'};
  runApp(await demoApp(demoBackendFor(query), query: query));
  await Future<void>.delayed(const Duration(seconds: 2));
  final app = _find(WidgetsBinding.instance.rootElement!);
  final tab = query['tab'];
  ProviderScope.containerOf(app!).read(routerProvider).go(tab == null ? shot.path : '${shot.path}?tab=$tab');
}

Element? _find(Element root) {
  if (root.widget is UniCouApp) return root;
  Element? found;
  root.visitChildren((e) => found ??= _find(e));
  return found;
}

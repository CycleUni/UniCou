import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/take_a_test.dart';
import 'seb_env_stub.dart' if (dart.library.js_interop) 'seb_env_web.dart' as env;

/// True inside Safe Exam Browser or Take a Test (web only). A signed-out student opening an exam there gets the short
/// code screen instead of the ordinary sign-in, whose school or CycleUni pages the exam browser cannot open.
final examBrowserProvider = Provider<bool>((ref) => env.inSafeExamBrowser() || ref.watch(inTakeATestProvider));

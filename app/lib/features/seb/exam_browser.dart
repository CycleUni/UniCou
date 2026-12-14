import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'exam_browser_stub.dart' if (dart.library.js_interop) 'exam_browser_web.dart' as impl;

/// True inside Safe Exam Browser or Take a Test (web only). A signed-out student opening an exam there gets the short
/// code screen instead of the ordinary sign-in, whose school or CycleUni pages the exam browser cannot open.
final examBrowserProvider = Provider<bool>((ref) => impl.inExamBrowser());

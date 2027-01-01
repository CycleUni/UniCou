import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The one-time sign-in code an exam's start URL carries inside Safe Exam Browser or Take a Test (`?exam_login=`,
/// docs/05-seb-api.md §4). Read from the address the app was opened at, before the router rewrites it.
final examLoginCodeProvider = Provider<String?>((ref) => null);

/// The code in [opened], when the app was opened with one.
String? examLoginCodeIn(Uri opened) {
  final code = opened.queryParameters['exam_login'];
  return code == null || code.isEmpty ? null : code;
}

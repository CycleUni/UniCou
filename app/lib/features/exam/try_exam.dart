import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What "Try as a student" does for an activity; null where there is nothing to try. Only the demo (lib/demo/) sets it.
final tryExamProvider = Provider<VoidCallback? Function(String activityId)>(
  (_) =>
      (_) => null,
);

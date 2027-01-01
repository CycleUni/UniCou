import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The App goes to the background and comes back.
void leaveApp(WidgetTester tester) {
  for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

void returnToApp(WidgetTester tester) {
  for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

void leaveAndReturn(WidgetTester tester) {
  leaveApp(tester);
  returnToApp(tester);
}

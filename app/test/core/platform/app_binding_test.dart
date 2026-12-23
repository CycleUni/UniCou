import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' show expect, isTrue, isEmpty, test;
import 'package:unicou_app/core/platform/app_binding.dart';

/// Not a widget test: it needs the App's own binding, and the moment between the first build and the first layout.
void main() {
  test('the page may get the browser focus before its first layout', () async {
    AppBinding.ensureInitialized();
    final binding = WidgetsBinding.instance;
    final errors = <Object>[];
    FlutterError.onError = (d) => errors.add(d.exception);
    final nodes = [FocusNode(), FocusNode()];
    var sent = false;
    runApp(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) {
            // Right after the first build, before the layout of the first frame.
            if (!sent) {
              sent = true;
              scheduleMicrotask(() {
                expect(context.findRenderObject()!.debugNeedsLayout, isTrue);
                // ignore: invalid_use_of_protected_member
                binding.handleViewFocusChanged(
                  ViewFocusEvent(
                    viewId: binding.platformDispatcher.views.first.viewId,
                    state: ViewFocusState.focused,
                    direction: ViewFocusDirection.forward,
                  ),
                );
              });
            }
            return Column(
              children: [for (final n in nodes) Focus(focusNode: n, child: const SizedBox(width: 10, height: 10))],
            );
          },
        ),
      ),
    );
    await binding.waitUntilFirstFrameRasterized.timeout(const Duration(seconds: 5), onTimeout: () {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(errors, isEmpty);
    expect(nodes.first.hasFocus, isTrue);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/courses/join_code_card.dart';
import 'package:unicou_app/shared/projector/projector_qr.dart';
import 'package:unicou_app/shared/projector/projector_shell.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';
import 'projector_shell_test.dart' show projectorSizes;

void main() {
  group('links use the app\'s own routes under the site base', () {
    test('join page', () {
      expect(joinCourseLink(Uri.parse('https://unicou.example/')).toString(), 'https://unicou.example/courses/join');
      expect(
        joinCourseLink(Uri.parse('https://unicou.example/app/')).toString(),
        'https://unicou.example/app/courses/join',
        reason: 'route mode',
      );
      expect(joinCourseLink(Uri.parse('https://unicou.example/app')).toString(), 'https://unicou.example/app/courses/join');
    });

    test('check-in for a sheet', () {
      expect(
        checkInLink(Uri.parse('https://unicou.example/'), 'c1', 'a1').toString(),
        'https://unicou.example/courses/c1/attendance/check-in?sheet=a1',
      );
      expect(
        checkInLink(Uri.parse('https://unicou.example/app/'), 'c1', 'a1').toString(),
        'https://unicou.example/app/courses/c1/attendance/check-in?sheet=a1',
      );
    });
  });

  group('projectorQrSize', () {
    test('beside the content it follows the height and a third of the width', () {
      expect(projectorQrSize(const Size(1200, 500), wide: true), 384, reason: '1200 / 3.125');
      expect(projectorQrSize(const Size(1600, 300), wide: true), 300);
      expect(projectorQrSize(const Size(1600, 800), wide: true), 420);
    });

    test('is clamped to 96..420 and leaves room for the caption', () {
      expect(projectorQrSize(const Size(3000, 2000), wide: true), 420);
      expect(projectorQrSize(const Size(200, 100), wide: true), 96);
      expect(projectorQrSize(const Size(800, 1000), wide: false), 420);
      expect(projectorQrSize(const Size(800, 1000), wide: false, captionHeight: 200), 250);
    });
  });

  testWidgets('the QR is black on white with a quiet zone, whatever the theme, and says what it is', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(
      tester,
      const ProjectorMode(
        child: ProjectorQr(data: 'https://x.test/courses/join', label: 'Join page QR', size: 240),
      ),
    );
    expect(tester.widget<ProjectorQr>(find.byKey(const ValueKey('projector-qr'))).data, 'https://x.test/courses/join');
    final qr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(qr.backgroundColor, const Color(0xFFFFFFFF));
    expect(qr.eyeStyle.color, const Color(0xFF000000));
    expect(qr.dataModuleStyle.color, const Color(0xFF000000));
    expect(qr.padding, EdgeInsets.all(ProjectorQr.quietZone(240)));
    expect(ProjectorQr.quietZone(240), 240 * 0.12);
    expect(find.bySemanticsLabel('Join page QR'), findsOneWidget);
    expect(tester.getSize(find.byType(QrImageView)), const Size(240, 240));
    handle.dispose();
  });

  testWidgets('the join code full screen shows the code and a QR to the join page on every shape', (tester) async {
    for (final e in projectorSizes.entries) {
      await pumpApp(
        tester,
        Builder(
          builder: (context) => UButton(
            key: const ValueKey('open'),
            onPressed: () => showJoinCodeFullScreen(context, title: 'Algorithms 101', code: 'AB12CD'),
            label: const Text('open'),
          ),
        ),
        size: e.value,
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: e.key);
      expect(find.byKey(const ValueKey('projected-code')), findsOneWidget, reason: e.key);
      final data = tester.widget<ProjectorQr>(find.byKey(const ValueKey('projector-qr'))).data;
      expect(data, endsWith('/courses/join'), reason: e.key);
      expect(data, isNot(contains('AB12CD')), reason: 'no link carries the code');
      expect(find.byKey(const ValueKey('projector-status')), findsNothing, reason: 'no course, no live connection');
      expect(
        find.descendant(of: find.byType(ProjectorShell), matching: find.byType(Scrollable)),
        findsNothing,
        reason: e.key,
      );
      final box = tester.getRect(find.byKey(const ValueKey('projector-qr')));
      expect(box.right, lessThanOrEqualTo(e.value.width), reason: e.key);
      expect(box.bottom, lessThanOrEqualTo(e.value.height), reason: e.key);
      await tester.pumpWidget(const SizedBox());
    }
  });
}

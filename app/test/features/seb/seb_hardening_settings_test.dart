import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/seb/seb_repository.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// The exam-room options (open book, narrow URL filter, proctor password) and the honest wording around them.
void main() {
  group('models', () {
    test('open book and the narrow URL filter are off unless the API says so, and go back only when on', () {
      expect(SebOptions.fromJson(const {}).openBook, isFalse);
      expect(SebOptions.fromJson(const {}).narrowUrlFilter, isFalse);
      final o = SebOptions.fromJson({'open_book': true, 'narrow_url_filter': true});
      expect(o.openBook, isTrue);
      expect(o.narrowUrlFilter, isTrue);
      expect(o.toJson(), {'open_book': true, 'narrow_url_filter': true});
      expect(const SebOptions().toJson(), isEmpty);
    });

    test('the settings say whether a proctor password is set, never the password', () {
      expect(SebSettings.fromJson({'has_proctor_password': true}).hasProctorPassword, isTrue);
      expect(SebSettings.fromJson(const {}).hasProctorPassword, isFalse);
    });

    test('proctor password: absent keeps it, empty removes it, text sets it', () {
      Map<String, dynamic> body(String? p) => SebSettingsInput(
        mode: SebMode.required,
        verify: SebVerify.configKey,
        bek: const [],
        options: const SebOptions(),
        proctorPassword: p,
      ).toJson();
      expect(body(null).containsKey('proctor_password'), isFalse);
      expect(body('').containsKey('proctor_password'), isTrue);
      expect(body('')['proctor_password'], isNull);
      expect(body('Room-204!')['proctor_password'], 'Room-204!');
    });

    test('the status says whether the exam is open book', () {
      expect(SebStatus.fromJson({'open_book': true}).openBook, isTrue);
      expect(SebStatus.fromJson(const {}).openBook, isFalse);
    });
  });

  group('settings page', () {
    const route = '/courses/c1/activities/a1/seb';
    Map<String, Object?> settings({bool proctor = false, bool template = true, Map<String, Object?> options = const {}}) => {
      'mode': 'required',
      'verify': 'config_key',
      'bek': <String>[],
      'options': options,
      'has_quit_password': false,
      'has_proctor_password': proctor,
      'template': {'present': template},
      'config_key': 'c' * 64,
      'start_url': 'https://x.test/a',
      'take_a_test': {'mode': 'off'},
      'exempt': <Object>[],
    };

    Future<(FakeApi, List<Map<String, dynamic>>)> api(Map<String, Object?> s) async {
      final saved = <Map<String, dynamic>>[];
      final a = await signedInApi({
        ...courseRoutes(),
        'GET /activities/a1/seb/settings': (o) async => json(s),
        'GET /activities/a1/seb/events': (o) async => json({'results': <Object>[], 'next_cursor': null}),
        'PUT /activities/a1/seb/settings': (o) async {
          final body = o.data is String ? jsonDecode(o.data as String) : o.data;
          saved.add(Map<String, dynamic>.from(body as Map));
          return json(s);
        },
      });
      return (a, saved);
    }

    // D33: verification, features and the exam-room options fold into the advanced section.
    Future<void> expandAdvanced(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('seb-advanced')));
      await tester.pumpAndSettle();
    }

    testWidgets('the exam-room block: open book and narrow filter off by default, saved when switched on', (tester) async {
      final (a, saved) = await api(settings());
      await bootApp(tester, a, location: route, size: const Size(900, 9000));
      await expandAdvanced(tester);
      for (final k in ['seb-open-book', 'seb-narrow-filter', 'seb-proctor-password']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      expect(find.byKey(const ValueKey('seb-proctor-clear')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('seb-open-book')));
      await tester.tap(find.byKey(const ValueKey('seb-narrow-filter')));
      await tester.enterText(find.byKey(const ValueKey('seb-proctor-password')), 'Room-204!');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('seb-save')));
      await tester.pumpAndSettle();
      expect(saved.single['options'], containsPair('open_book', true));
      expect(saved.single['options'], containsPair('narrow_url_filter', true));
      expect(saved.single['proctor_password'], 'Room-204!');
    });

    testWidgets('a proctor password that SEB could not read everywhere is refused before saving', (tester) async {
      final (a, saved) = await api(settings());
      await bootApp(tester, a, location: route, size: const Size(900, 9000));
      await expandAdvanced(tester);
      await tester.enterText(find.byKey(const ValueKey('seb-proctor-password')), '考場密碼');
      await tester.tap(find.byKey(const ValueKey('seb-save')));
      await tester.pumpAndSettle();
      expect(saved, isEmpty);
      expect(find.text('請用至少 4 個英文字母、數字或一般符號'), findsOneWidget);
    });

    testWidgets('a set proctor password can be removed; the template note says an upload’s own encryption is not kept', (tester) async {
      final (a, saved) = await api(settings(proctor: true));
      await bootApp(tester, a, location: route, size: const Size(900, 9000));
      await expandAdvanced(tester);
      expect(find.byKey(const ValueKey('seb-template-encryption')), findsNothing); // encrypted with the proctor password
      await tester.tap(find.byKey(const ValueKey('seb-proctor-clear')));
      await tester.tap(find.byKey(const ValueKey('seb-save')));
      await tester.pumpAndSettle();
      expect(saved.single.containsKey('proctor_password'), isTrue);
      expect(saved.single['proctor_password'], isNull);
    });

    testWidgets('without a proctor password the template section warns that its encryption is dropped', (tester) async {
      final (a, _) = await api(settings());
      await bootApp(tester, a, location: route, size: const Size(900, 9000));
      await expandAdvanced(tester);
      expect(find.byKey(const ValueKey('seb-template-encryption')), findsOneWidget);
    });

    testWidgets('honest wording: no promise that SEB proves anything; quit password and “either” are explained', (tester) async {
      final (a, _) = await api(settings());
      await bootApp(tester, a, location: route, size: const Size(900, 9000));
      await expandAdvanced(tester);
      expect(find.textContaining('可確認考生使用的是指定設定的 SEB'), findsNothing);
      expect(find.textContaining('未使用者無法檢視題目與作答'), findsNothing);
      expect(find.textContaining('無法保證'), findsWidgets);
      expect(find.textContaining('未加鹽的 SHA-256'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sec-method')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SEB 或 Take a Test（學生任選）').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('整體防護強度等同 Take a Test'), findsOneWidget);
    });
  });
}

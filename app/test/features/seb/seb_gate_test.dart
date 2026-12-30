import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/network/take_a_test.dart';
import 'package:unicou_app/core/platform/file_saver.dart';
import 'package:unicou_app/features/exam/monitor_device.dart';
import 'package:unicou_app/features/seb/seb_gate.dart';
import 'package:unicou_app/features/seb/seb_repository.dart';
import 'package:unicou_app/features/seb/seb_required_view.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/deferred_part.dart';

import '../../helpers/pump.dart';

class _Files implements SebRepository {
  final asked = <String>[];

  @override
  Future<Uint8List> personalConfigFile(String aid) async {
    asked.add('personal:$aid');
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<Uint8List> configFile(String aid) async {
    asked.add('class:$aid');
    return Uint8List(0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repo implements SebRepository {
  _Repo(this.answer);
  final SebStatus answer;

  @override
  Future<SebStatus> status(String aid) async => answer;

  @override
  Future<({String code, int expiresIn})> shortCode(String aid) async => (code: 'ABCD-EFGH', expiresIn: 300);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const MonitorDeviceType _windowsWeb = (client: 'web', os: 'windows', browser: 'edge');
const MonitorDeviceType _macWeb = (client: 'web', os: 'macos', browser: 'safari');
const MonitorDeviceType _androidWeb = (client: 'web', os: 'android', browser: 'chrome');
const MonitorDeviceType _iosApp = (client: 'ios', os: 'ios', browser: null);
const MonitorDeviceType _androidApp = (client: 'android', os: 'android', browser: null);

void main() {
  group('which ways in this device can use', () {
    test('Windows in a browser: SEB and Take a Test', () {
      expect(secMethodsOnThisDevice(seb: true, takeATest: true, device: _windowsWeb), (seb: true, takeATest: true));
    });
    test('a Mac: SEB only, Take a Test is Windows-only', () {
      expect(secMethodsOnThisDevice(seb: true, takeATest: true, device: _macWeb), (seb: true, takeATest: false));
    });
    test('the iOS App: SEB for iOS, never Take a Test', () {
      expect(secMethodsOnThisDevice(seb: true, takeATest: true, device: _iosApp), (seb: true, takeATest: false));
    });
    test('Android, App or browser: neither', () {
      expect(secMethodsOnThisDevice(seb: true, takeATest: true, device: _androidApp), (seb: false, takeATest: false));
      expect(secMethodsOnThisDevice(seb: true, takeATest: true, device: _androidWeb), (seb: false, takeATest: false));
    });
    test('only what the exam offers', () {
      expect(secMethodsOnThisDevice(seb: false, takeATest: true, device: _windowsWeb), (seb: false, takeATest: true));
    });
  });

  group('the required screen', () {
    Future<void> pumpView(WidgetTester tester, MonitorDeviceType device, {bool seb = true, bool tat = true}) =>
        pumpApp(tester, SebRequiredView(activityId: 'a1', onRecheck: () {}, seb: seb, takeATest: tat, device: device));

    testWidgets('Windows browser offers both', (tester) async {
      await pumpView(tester, _windowsWeb);
      expect(find.byKey(const ValueKey('seb-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('tat-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('tat-gate-how')), findsOneWidget);
      expect(find.byKey(const ValueKey('sec-gate-need-computer')), findsNothing);
    });

    testWidgets('the settings file is the student’s own, from their launch link, not the class-wide one', (tester) async {
      final files = _Files();
      final saved = <String>[];
      await pumpApp(
        tester,
        SebRequiredView(activityId: 'a1', onRecheck: () {}, device: _windowsWeb),
        overrides: [
          sebRepositoryProvider.overrideWithValue(files),
          fileSaverProvider.overrideWithValue((name, bytes, mime) async => saved.add('$name:${bytes.length}')),
        ],
      );
      await tester.tap(find.byKey(const ValueKey('seb-download')));
      await tester.pumpAndSettle();
      expect(files.asked, ['personal:a1']);
      expect(saved, ['exam.seb:3']);
    });

    testWidgets('outside the classroom network: says so', (tester) async {
      await pumpApp(tester, SebRequiredView(activityId: 'a1', onRecheck: () {}, device: _windowsWeb, reason: 'seb.network'));
      expect(find.byKey(const ValueKey('seb-gate-network')), findsOneWidget);
    });

    testWidgets('outside the classroom network, already in Take a Test: nothing to open again', (tester) async {
      await pumpApp(
        tester,
        SebRequiredView(activityId: 'a1', onRecheck: () {}, device: _windowsWeb, seb: false, takeATest: true, reason: 'seb.network'),
        overrides: [inTakeATestProvider.overrideWithValue(true)],
      );
      expect(find.byKey(const ValueKey('tat-open')), findsNothing);
      expect(find.byKey(const ValueKey('sec-gate-body')), findsNothing);
      expect(find.byKey(const ValueKey('seb-gate-network')), findsOneWidget);
      expect(find.byKey(const ValueKey('seb-recheck')), findsOneWidget);
    });

    testWidgets('Android App: no buttons that cannot work, the student is told to use a computer', (tester) async {
      await pumpView(tester, _androidApp);
      expect(find.byKey(const ValueKey('seb-open')), findsNothing);
      expect(find.byKey(const ValueKey('tat-open')), findsNothing);
      expect(find.byKey(const ValueKey('seb-download')), findsNothing);
      expect(find.byKey(const ValueKey('sec-gate-need-computer')), findsOneWidget);
      expect(find.byKey(const ValueKey('seb-recheck')), findsOneWidget);
    });

    testWidgets('Take a Test only, on a Mac: told to use a computer that has it', (tester) async {
      await pumpView(tester, _macWeb, seb: false);
      expect(find.byKey(const ValueKey('tat-open')), findsNothing);
      expect(find.byKey(const ValueKey('tat-gate-how')), findsNothing);
      expect(find.byKey(const ValueKey('sec-gate-need-computer')), findsOneWidget);
      expect(find.text('這份考試需要使用 Windows 電腦'), findsOneWidget);
      expect(find.textContaining('請改用 Windows 電腦'), findsOneWidget);
      expect(find.textContaining('Take a Test'), findsNothing); // a device that cannot run it is not told its name
    });

    testWidgets('any device can get a short code to type in the exam browser (§4.3)', (tester) async {
      await pumpApp(
        tester,
        SebRequiredView(activityId: 'a1', onRecheck: () {}, device: _androidApp),
        overrides: [
          sebRepositoryProvider.overrideWithValue(
            _Repo(const SebStatus(mode: SebMode.required, required: true, exempt: false, satisfied: false)),
          ),
        ],
      );
      await tester.tap(find.byKey(const ValueKey('seb-short-code-get')));
      await tester.pumpAndSettle();
      expect(find.text('ABCD-EFGH'), findsOneWidget);
      expect(find.textContaining('5 分鐘內有效'), findsOneWidget);
    });

    testWidgets('Android App, SEB or Take a Test: told to use a computer, no product names', (tester) async {
      await pumpView(tester, _androidApp);
      expect(find.text('這份考試需要在電腦上作答'), findsOneWidget);
      expect(find.textContaining('Take a Test'), findsNothing);
      expect(find.textContaining('Safe Exam Browser'), findsNothing);
    });
  });

  group('loaded only when used', () {
    testWidgets('nothing required and no checks: the exam shows and no protection part is fetched', (tester) async {
      const status = SebStatus(mode: SebMode.off, required: false, exempt: false, satisfied: true);
      await pumpApp(
        tester,
        const SebGate(
          activityId: 'a1',
          child: Text('paper', key: ValueKey('paper')),
        ),
        overrides: [sebRepositoryProvider.overrideWithValue(_Repo(status))],
      );
      expect(find.byKey(const ValueKey('paper')), findsOneWidget);
      expect(DeferredPart.isLoaded('seb-required'), isFalse);
    });

    testWidgets('required and not satisfied: the required screen is fetched and shown', (tester) async {
      const status = SebStatus(mode: SebMode.required, required: true, exempt: false, satisfied: false);
      await pumpApp(
        tester,
        const SebGate(
          activityId: 'a1',
          child: Text('paper', key: ValueKey('paper')),
        ),
        overrides: [sebRepositoryProvider.overrideWithValue(_Repo(status))],
      );
      expect(find.byKey(const ValueKey('seb-required')), findsOneWidget);
      expect(find.byKey(const ValueKey('paper')), findsNothing);
      expect(DeferredPart.isLoaded('seb-required'), isTrue);
    });

    testWidgets('while a part downloads, the loading animation shows; a failure offers a retry', (tester) async {
      final gate = Completer<void>();
      var attempts = 0;
      Future<void> load() {
        attempts++;
        return attempts == 1 ? gate.future : Future.value();
      }

      await pumpApp(
        tester,
        DeferredPart(
          id: 'test-part',
          load: load,
          builder: (_) => const Text('ready', key: ValueKey('ready')),
        ),
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('deferred-loading')), findsOneWidget);
      expect(find.text('正在載入考試防護…'), findsOneWidget);
      gate.completeError(StateError('offline'));
      await tester.pump();
      expect(find.byKey(const ValueKey('deferred-loading')), findsNothing);
      await tester.tap(find.byType(UButton).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ready')), findsOneWidget);
    });
  });
}

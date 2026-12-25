// The desktop apps' own extras (docs/02-SDD.md §22.83): menu commands and keys, dropped files, a pasted picture,
// "Show in Finder / Explorer", and the system's writing help during an exam.
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/platform/desktop_shell.dart';
import 'package:unicou_app/core/platform/file_saver.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/update/last_route.dart';
import 'package:unicou_app/shared/forms/error_banner.dart';
import 'package:unicou_app/shared/uploads/file_drop_area.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';
import 'package:unicou_app/shared/uploads/upload_tile.dart';

import '../features/assignments/assignments_test.dart' show hwJson, uploadRoutes;
import '../features/exam/exam_fixtures.dart';
import '../helpers/activity_fixtures.dart';
import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';
import '../helpers/pump.dart';

final _desktop = TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows});
const _channel = MethodChannel('com.cycleuni.unicou/desktop');

class _SavePanel extends FilePickerPlatform {
  Uri? answer;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    dynamic Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => answer;
}

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  late List<MethodCall> native;
  Uint8List? clipboard;

  setUp(() {
    native = [];
    clipboard = null;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      native.add(call);
      return call.method == 'clipboardImage' ? clipboard : null;
    });
  });

  /// What the runner sends.
  Future<Object?> send(WidgetTester tester, String method, Object? arguments, {bool settle = true}) async {
    final reply = Completer<Object?>();
    unawaited(
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
        (data) => reply.complete(const StandardMethodCodec().decodeEnvelope(data!)),
      ),
    );
    if (settle) await tester.pumpAndSettle();
    return reply.future;
  }

  String front(ProviderContainer c) => frontLocation(c.read(routerProvider).routerDelegate.currentConfiguration).path;

  test('the Windows keys; AltGr and Shift type characters', () {
    DesktopCommand? of(LogicalKeyboardKey k, {bool control = false, bool alt = false, bool shift = false}) =>
        desktopCommandFor(k, control: control, alt: alt, shift: shift);
    expect(of(LogicalKeyboardKey.digit1, control: true), DesktopCommand.home);
    expect(of(LogicalKeyboardKey.comma, control: true), DesktopCommand.settings);
    expect(of(LogicalKeyboardKey.f5), DesktopCommand.refresh);
    expect(of(LogicalKeyboardKey.arrowLeft, alt: true), DesktopCommand.back);
    expect(of(LogicalKeyboardKey.digit1), isNull);
    expect(of(LogicalKeyboardKey.digit2, control: true, alt: true), isNull);
    expect(of(LogicalKeyboardKey.keyR, control: true, shift: true), isNull);
  });

  testWidgets('phones have no desktop shell and no drop area', (tester) async {
    final c = await bootApp(tester, await signedInApi({...activityRoutes()}), location: '/courses/c1/activities/import');
    expect(c.read(desktopShellProvider), isNull);
    expect(_key('file-drop-area'), findsNothing);
    expect(find.text('也可以把檔案拖曳到這個視窗'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('menu commands move between the main pages, and not out of a form or an open dialog', (tester) async {
    final c = await bootApp(tester, await signedInApi({...activityRoutes()}), location: '/home', size: const Size(1280, 900));
    expect(await send(tester, 'command', 'courses'), isTrue);
    expect(front(c), '/courses');
    expect(await send(tester, 'command', 'settings'), isTrue);
    expect(front(c), '/me');
    expect(await send(tester, 'command', 'nonsense'), isFalse);

    unawaited(c.read(routerProvider).push('/courses/c1/activities/import'));
    await tester.pumpAndSettle();
    expect(await send(tester, 'command', 'home'), isFalse);
    expect(front(c), '/courses/c1/activities/import');
    expect(await send(tester, 'command', 'back'), isTrue);
    expect(front(c), '/me');

    unawaited(
      showDialog<void>(context: c.read(routerProvider).routerDelegate.navigatorKey.currentContext!, builder: (_) => const Text('dialog')),
    );
    await tester.pumpAndSettle();
    expect(await send(tester, 'command', 'home'), isFalse);
    expect(find.text('dialog'), findsOneWidget);
  }, variant: _desktop);

  testWidgets('refresh reloads the page in front', (tester) async {
    var loads = 0;
    await bootApp(
      tester,
      await signedInApi({
        ...activityRoutes(),
        'GET /courses': (o) async {
          loads++;
          return json({'results': <Object>[]});
        },
      }),
      location: '/courses',
      size: const Size(1280, 900),
    );
    final before = loads;
    expect(await send(tester, 'command', 'refresh'), isTrue);
    expect(loads, greaterThan(before));
  }, variant: _desktop);

  testWidgets('Ctrl+2 works on Windows only: a Mac has its menu bar', (tester) async {
    final c = await bootApp(tester, await signedInApi({...activityRoutes()}), location: '/home', size: const Size(1280, 900));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(front(c), defaultTargetPlatform == TargetPlatform.windows ? '/courses' : '/home');
  }, variant: _desktop);

  testWidgets('a question file dropped on the import page is previewed; another kind is refused', (tester) async {
    final dir = Directory.systemTemp.createTempSync('unicou');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/題目.csv')..writeAsStringSync('a,b');
    final api = await signedInApi({
      ...activityRoutes(),
      'POST /courses/c1/question-imports/preview': (o) async => FakeResponse.error(400, 'qimport.errNoHeader'),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/import');
    expect(native.map((c) => (c.method, c.arguments)), contains(('acceptDrops', true)));
    expect(find.text('也可以把檔案拖曳到這個視窗'), findsOneWidget);

    await send(tester, 'drop', ['${dir.path}/a.docx']);
    expect(find.textContaining('.xlsx .zip'), findsOneWidget);
    expect(api.calls('POST', '/courses/c1/question-imports/preview'), isEmpty);

    await tester.runAsync(() async {
      await send(tester, 'drop', [file.path], settle: false);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/question-imports/preview'), hasLength(1));
  }, variant: _desktop);

  testWidgets('a roster file is dropped on the import page, but not while rows are being pasted', (tester) async {
    final dir = Directory.systemTemp.createTempSync('unicou');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/名單.csv')..writeAsStringSync('name,email\n王小明,s1@example.edu\n');
    String? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async {
        sent = (o.data as Map)['csv'] as String;
        return FakeResponse.error(400, 'common.errValidation');
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster/import', size: const Size(1280, 900));
    await tester.tap(find.text('貼上名單'));
    await tester.pumpAndSettle();
    expect(native.last.arguments, isFalse, reason: 'the system shows no copy cursor');
    await send(tester, 'drop', [file.path]);
    expect(sent, isNull);

    await tester.tap(find.text('檔案'));
    await tester.pumpAndSettle();
    expect(native.last.arguments, isTrue);
    await tester.runAsync(() async {
      await send(tester, 'drop', [file.path], settle: false);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(sent, contains('王小明'));
  }, variant: _desktop);

  testWidgets('an assignment file is dropped on the page: the first one is uploaded, a folder is an error', (tester) async {
    final dir = Directory.systemTemp.createTempSync('unicou');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/心得.pdf')..writeAsBytesSync(List.filled(1500, 7));
    final tickets = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'GET /courses/c1/assignments': (o) async => json({
        'results': [hwJson('h1', staff: false)],
        'next_cursor': null,
      }),
      ...uploadRoutes('f1', tickets: tickets),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/assignments/h1');
    Future<void> drop(List<String> paths) async {
      await tester.runAsync(() async {
        await send(tester, 'drop', paths, settle: false);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
    }

    await drop([dir.path]);
    expect(tickets, isEmpty);
    expect(find.byType(ErrorBanner), findsOneWidget);

    await drop([file.path, '${dir.path}/second.pdf']);
    expect(tickets.single, containsPair('name', '心得.pdf'));
    expect(find.byType(ErrorBanner), findsNothing);
    expect(find.textContaining('心得.pdf'), findsWidgets);
  }, variant: _desktop);

  testWidgets('a saved file can be shown in Finder / File Explorer', (tester) async {
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final path = windows ? r'C:\Users\a\成績.xlsx' : '/Users/a/成績.xlsx';
    final before = FilePickerPlatform.instance;
    addTearDown(() => FilePickerPlatform.instance = before);
    final picker = FilePickerPlatform.instance = _SavePanel();
    final c = await bootApp(tester, await signedInApi({...activityRoutes()}), location: '/home', size: const Size(1280, 900));
    final save = c.read(
      Provider(
        (ref) =>
            () => saveWithDialog(ref, '成績.xlsx', Uint8List(1), 'x/y'),
      ),
    );

    await save();
    await tester.pumpAndSettle();
    expect(_key('saved-file'), findsNothing, reason: 'cancelled');

    picker.answer = Uri.file(path, windows: windows);
    await save();
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已下載 成績.xlsx'), findsOneWidget);
    await tester.tap(find.text(windows ? '在檔案總管中顯示' : '在 Finder 中顯示'));
    await tester.pumpAndSettle();
    expect((native.last.method, native.last.arguments), ('reveal', path));
  }, variant: _desktop);

  testWidgets('only the page in front takes files, and the window stops taking them when it is gone', (tester) async {
    final dropped = <String>[];
    Widget area(String name, {bool on = true}) =>
        FileDropArea(onFile: on ? (_, file) => dropped.add('$name:$file') : null, child: Text(name));
    final nav = GlobalKey<NavigatorState>();
    await pumpApp(
      tester,
      Navigator(
        key: nav,
        onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => area('below')),
      ),
    );
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => area('off', on: false))));
    await tester.pumpAndSettle();
    await send(tester, 'drop', ['/x/1.png']);
    expect(dropped, isEmpty);
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    await send(tester, 'dragging', true);
    await send(tester, 'drop', [r'C:\x\2.png']);
    expect(dropped, ['below:2.png']);
    await tester.pumpWidget(const SizedBox());
    expect(native.last.arguments, isFalse);
  }, variant: _desktop);

  testWidgets('a picture is pasted from the clipboard, or the App says there is none', (tester) async {
    PickedFile? picked;
    await pumpApp(
      tester,
      Consumer(
        builder: (context, ref, _) =>
            TextButton(onPressed: () async => picked = await pickUploadFile(context, ref, imagesOnly: true), child: const Text('pick')),
      ),
    );
    await tester.tap(find.text('pick'));
    await tester.pumpAndSettle();
    await tester.tap(_key('pick-clipboard'));
    await tester.pumpAndSettle();
    expect(find.text('剪貼簿裡沒有圖片'), findsOneWidget);
    expect(picked, isNull);

    clipboard = Uint8List.fromList([1, 2, 3]);
    await tester.tap(find.text('pick'));
    await tester.pumpAndSettle();
    await tester.tap(_key('pick-clipboard'));
    await tester.pumpAndSettle();
    expect((picked!.name, picked!.size), ('clipboard.png', 3));
  }, variant: _desktop);

  testWidgets('writing help is off while an exam is in front, and commands do not leave it', (tester) async {
    final c = await bootApp(tester, await signedInApi({...activityRoutes()}), location: '/home', size: const Size(1280, 900));
    List<Object?> help() => [
      for (final call in native)
        if (call.method == 'writingHelp') call.arguments,
    ];
    expect(help(), isEmpty);
    c.read(routerProvider).go('/courses/c1/exam/a1');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(help(), [false]);
    expect(c.read(desktopShellProvider)!.run(DesktopCommand.home), isFalse);
    c.read(routerProvider).go('/home');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(help(), [false, true]);
  }, variant: _desktop);

  testWidgets('the same for an exam opened from the list of activities, and only while it can be answered', (tester) async {
    final ends = DateTime.now().millisecondsSinceEpoch + 600000;
    final items = [examItem('i2', type: 'text', prompt: '說明理由', withKey: false)];
    final api = await signedInApi({
      ...activityRoutes(role: 'student'),
      'GET /activities/q1/exam-entry': (o) async => json({'state': 'started', 'run_no': 1}),
      'GET /activities/q1': (o) async => json(examJson(student: true, items: items, endsAt: ends, mySubmission: submissionJson())),
      'GET /activities/q1/my-response': (o) async => json({
        'source': 'live',
        'phase': 'open',
        'run_no': 1,
        'answer_mode': 'individual',
        'submission': submissionJson(),
        'results': <Object>[],
      }),
    }, me: meJson(id: 's1', role: 'student'));
    final c = await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false, size: const Size(1280, 1600));
    await connectLive(
      tester,
      api,
      activities: [liveActivity(kind: 'exam', endsAt: ends, items: items)],
    );
    await tester.pump(const Duration(seconds: 1));
    List<Object?> help() => [
      for (final call in native)
        if (call.method == 'writingHelp') call.arguments,
    ];
    expect(help(), [false]);
    expect(c.read(desktopShellProvider)!.run(DesktopCommand.refresh), isFalse);
    c.read(routerProvider).go('/home');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(help(), [false, true]);
  }, variant: _desktop);
}

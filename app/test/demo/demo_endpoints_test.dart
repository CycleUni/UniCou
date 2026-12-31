import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/demo/demo_world.dart';

/// Every request the App's source can make has a plan in the demo (DemoWorld.routes / DemoWorld.refused), so a new one
/// is noticed here rather than as an error page on the help centre.
void main() {
  /// Path prefixes the source keeps in a helper.
  const prefixes = {r'$_base': '/me/question-sets', r'${_base(cid)}': '/courses/c1/question-imports'};

  /// Not asked in the demo: sign-in (its session is given), the config of the real start-up, a page of its own files.
  const elsewhere = {'POST /auth/exam-login', 'POST /auth/refresh', 'GET /config'};

  test('the demo knows every request in lib/', () {
    final call = RegExp(
      r"""(?:\.(get|post|put|patch|delete|download)(?:<[^;(]*?>)?|\b(_get))\(\s*(?:[^'";{}()]*\?\s*)?('(?:[^'\\]|\\.)*'|_base\b)""",
      multiLine: true,
    );
    final found = <String, String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.contains('lib/demo/') || f.path.contains('lib/l10n/')) continue;
      final source = f.readAsStringSync();
      for (final m in call.allMatches(source)) {
        var path = m.group(3)!.replaceAll("'", '');
        if (path == '_base') path = r'$_base';
        for (final p in prefixes.entries) {
          if (path.startsWith(p.key)) path = p.value + path.substring(p.key.length);
        }
        if (!path.startsWith('/')) continue;
        path = path.replaceAll(RegExp(r'\$\{[^}]*\}|\$\w+'), 'x1');
        found['${(m.group(1) ?? 'get').toUpperCase()} $path'] = f.path;
      }
    }
    expect(found.length, greaterThan(230), reason: 'the scan still finds the calls');
    final world = DemoBackend().world;
    final missing = [
      for (final e in found.entries)
        if (!elsewhere.contains(e.key) && !world.knows(e.key.split(' ').first, e.key.split(' ').last)) '${e.key}   (${e.value})',
    ];
    expect(missing, isEmpty, reason: '${missing.join('\n')}\nanswer it in DemoWorld.routes or list it in DemoWorld.refused');
  });

  test('what the demo refuses is only what a page alone cannot do', () {
    final world = DemoBackend().world;
    final both = world.routes.keys.where(DemoWorld.refused.contains);
    expect(both, isEmpty, reason: 'answered and refused at once');
    // Sign-in and the account itself (a new passkey is made by the device and checked by the server), this device's push, secure browsers, slide decks, and files a server makes.
    final kinds = RegExp(
      r'^\w+ (/auth/|/me$|/me/(passkeys/register|data-export|teacher-application|teacher-invite/open|push-tokens)|/activities/:id/(seb|take-a-test|live-activity)/|'
      r'/courses/:cid/(slides|gradebook/(inspect|preflight|fill)|question-exports/qti))',
    );
    expect(DemoWorld.refused.where((r) => !kinds.hasMatch(r)), isEmpty);
  });
}

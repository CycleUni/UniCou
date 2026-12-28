// Writes the Safe Exam Browser settings files the demo's SEB exam links to (SDD §22.79), one per language, in the format of
// api/src/services/seb/file.ts: gzip(`plnd` + gzip(plist XML)), not encrypted and with no quit password.
//
//   dart run tool/gen_demo_seb.dart --out build/demo --origin https://unicou.app    # the first --origin is used
import 'dart:convert';
import 'dart:io';

import 'package:unicou_app/demo/demo_exams.dart';

/// The settings file for the site at [origin], as bytes.
List<int> demoSebBytes({required String origin, required bool english}) {
  final demo = '$origin/demo/';
  final settings = <String, Object>{
    'originatorVersion': 'UniCou',
    'startURL': '$demo?exam=${DemoExam.seb.param(english: english)}',
    'quitURL': '$demo${demoSebQuit(english: english)}',
    'allowQuit': true,
    'sendBrowserExamKey': true,
    'URLFilterEnable': true,
    'URLFilterEnableContentFilter': false,
    // The folder itself too: SEB may match its address without the last slash.
    'urlFilterRules': [
      for (final expression in ['$origin/demo', '$demo*'])
        <String, Object>{'action': 1, 'active': true, 'expression': expression, 'expressionIsRegex': false},
    ],
    'examSessionClearCookiesOnStart': true,
    'browserViewMode': 1,
  };
  final xml = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<plist version="1.0">',
    ..._plist(settings),
    '</plist>',
  ].join('\n');
  return gzip.encode([...ascii.encode('plnd'), ...gzip.encode(utf8.encode(xml))]);
}

/// The lines of one value, as api/src/services/seb/plist.ts writes them (keys sorted).
Iterable<String> _plist(Object value) sync* {
  switch (value) {
    case final bool b:
      yield '<$b/>';
    case final int n:
      yield '<integer>$n</integer>';
    case final String s:
      yield '<string>${_escape(s)}</string>';
    case final List<Object> list:
      yield '<array>';
      for (final item in list) {
        yield* _plist(item);
      }
      yield '</array>';
    case final Map<String, Object> dict:
      yield '<dict>';
      for (final key in dict.keys.toList()..sort()) {
        yield '<key>${_escape(key)}</key>';
        yield* _plist(dict[key]!);
      }
      yield '</dict>';
  }
}

String _escape(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// Writes both files under `--out` (the demo's folder) and returns the exit code.
int run(List<String> args) {
  String? valueOf(String name) {
    final i = args.indexOf(name);
    return i < 0 || i + 1 >= args.length || args[i + 1].startsWith('--') ? null : args[i + 1];
  }

  final out = valueOf('--out');
  final site = Uri.tryParse(valueOf('--origin') ?? '');
  if (out == null || out.isEmpty || site == null || !(site.isScheme('http') || site.isScheme('https')) || site.host.isEmpty) {
    stderr.writeln('usage: dart run tool/gen_demo_seb.dart --out <demo dir> --origin <https://site>');
    return 64;
  }
  for (final english in [false, true]) {
    File('$out/${demoSebFile(english: english)}')
      ..createSync(recursive: true)
      ..writeAsBytesSync(demoSebBytes(origin: site.origin, english: english));
  }
  stdout.writeln('wrote the SEB files for ${site.origin} into $out');
  return 0;
}

void main(List<String> args) => exitCode = run(args);

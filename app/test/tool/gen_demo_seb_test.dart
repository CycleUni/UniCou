// tool/gen_demo_seb.dart: the demo's SEB settings files, in the format of api/src/services/seb/file.ts.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/gen_demo_seb.dart';

void main() {
  String xmlOf(List<int> file) {
    final data = gzip.decode(file);
    expect(ascii.decode(data.sublist(0, 4)), 'plnd');
    return utf8.decode(gzip.decode(data.sublist(4)));
  }

  String plist(String start, String quit, List<String> rules) => [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<plist version="1.0">',
    '<dict>',
    '<key>URLFilterEnable</key>',
    '<true/>',
    '<key>URLFilterEnableContentFilter</key>',
    '<false/>',
    '<key>allowQuit</key>',
    '<true/>',
    '<key>browserViewMode</key>',
    '<integer>1</integer>',
    '<key>examSessionClearCookiesOnStart</key>',
    '<true/>',
    '<key>originatorVersion</key>',
    '<string>UniCou</string>',
    '<key>quitURL</key>',
    '<string>$quit</string>',
    '<key>sendBrowserExamKey</key>',
    '<true/>',
    '<key>startURL</key>',
    '<string>$start</string>',
    '<key>urlFilterRules</key>',
    '<array>',
    for (final rule in rules) ...[
      '<dict>',
      '<key>action</key>',
      '<integer>1</integer>',
      '<key>active</key>',
      '<true/>',
      '<key>expression</key>',
      '<string>$rule</string>',
      '<key>expressionIsRegex</key>',
      '<false/>',
      '</dict>',
    ],
    '</array>',
    '</dict>',
    '</plist>',
  ].join('\n');

  test('the file starts the SEB exam in its language, stays in /demo/ and has no quit password', () {
    for (final (english, start, quit) in [
      (false, 'https://unicou.app/demo/?exam=seb', 'https://unicou.app/demo/?quit=seb'),
      (true, 'https://unicou.app/demo/?exam=seb-en', 'https://unicou.app/demo/?quit=seb-en'),
    ]) {
      final xml = xmlOf(demoSebBytes(origin: 'https://unicou.app', english: english));
      expect(xml, plist(start, quit, ['https://unicou.app/demo', 'https://unicou.app/demo/*']));
      expect(xml, isNot(contains('hashedQuitPassword')));
    }
  });

  test('values are escaped', () {
    final xml = xmlOf(demoSebBytes(origin: 'https://a&<b>', english: false));
    expect(xml, contains('<string>https://a&amp;&lt;b&gt;/demo/*</string>'));
  });

  test('writes both files under the demo\'s folder, with the first origin', () {
    final out = Directory.systemTemp.createTempSync('demo_seb');
    addTearDown(() => out.deleteSync(recursive: true));
    expect(run(['--out', out.path, '--origin', 'http://localhost:8787/', '--origin', 'http://127.0.0.1:8787']), 0);
    for (final (name, english) in [('seb/exam-zh.seb', false), ('seb/exam-en.seb', true)]) {
      final file = File('${out.path}/$name').readAsBytesSync();
      expect(
        xmlOf(file),
        xmlOf(demoSebBytes(origin: 'http://localhost:8787', english: english)),
        reason: name,
      );
    }
  });

  test('a missing or malformed argument is refused', () {
    final out = '${Directory.systemTemp.path}/demo_seb_never';
    for (final args in [
      <String>[],
      ['--out', out],
      ['--origin', 'https://unicou.app'],
      ['--out', out, '--origin'],
      ['--origin', 'https://unicou.app', '--out'],
      ['--out', '--origin', 'https://unicou.app'],
      ['--out', out, '--origin', ''],
      ['--out', out, '--origin', 'unicou.app'],
      ['--out', out, '--origin', 'https://'],
      ['--out', out, '--origin', 'ftp://unicou.app'],
      ['--out', out, '--origin', 'http://[x'],
    ]) {
      expect(run(args), 64, reason: '$args');
    }
    expect(Directory(out).existsSync(), isFalse);
  });
}

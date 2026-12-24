// Checks that every non-error UI string of the template (app_zh.arb) is really translated in the other languages
// (error codes and validation keys are covered by tool/check_error_codes.dart).
//
//   dart run tool/check_l10n.dart
//
// Fails when, in app_en.arb:
//   - a key is missing, or present without a key in the template;
//   - the value is identical to the Chinese one (the usual way a string is "translated" by copying it), unless the key
//     is in [sameAsTemplate] (brand names, formats and placeholders-only strings that are the same in every language);
//   - the value still contains Chinese characters, unless the key is in [mayQuoteChinese] (strings that show a Chinese
//     example or a language's own name on purpose);
//   - it uses other placeholders than the template ({name} and plural / select arguments at the top level).
import 'dart:convert';
import 'dart:io';

const templatePath = 'lib/l10n/app_zh.arb';
const otherPaths = ['lib/l10n/app_en.arb'];

/// Same text in every language, on purpose.
const sameAsTemplate = {
  // Product names on the exam monitor.
  'examMonitorDeviceWeb',
  'examMonitorDeviceIosApp',
  'examMonitorDeviceAndroidApp',
  'examMonitorDeviceMacosApp',
  'examMonitorDeviceWindowsApp',
  'examMonitorDeviceOsWindows',
  'examMonitorDeviceOsMacos',
  'examMonitorDeviceOsLinux',
  'examMonitorDeviceOsChromeos',
  'examMonitorDeviceOsIos',
  'examMonitorDeviceOsAndroid',
  'examMonitorDeviceBrowserChrome',
  'examMonitorDeviceBrowserEdge',
  'examMonitorDeviceBrowserFirefox',
  'examMonitorDeviceBrowserSafari',
  'examMonitorDeviceBrowserOpera',
  'examMonitorDeviceBrowserSamsung',
  'appTitle',
  'languageEn',
  'languageZhTw',
  'fieldEmail',
  'exportFormatCsv',
  'secMethodSeb',
  'secMethodTat',
  'peerTotalOf',
  'homeDueWeekday',
  'homeDueDate',
};

/// May quote Chinese in another language: the language's own name, or an example of what to type.
const mayQuoteChinese = {
  'languageZhTw',
  'importIntro',
  'importIntroCsv',
  'importReportHint',
  'qimpIntro',
  'importGroupNote',
  'qimpZuvioHint',
};

final _cjk = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff]');

/// Argument names at the top level of an ICU message: `{n}`, `{n, plural, ...}`; nested branch texts are skipped.
Set<String> topLevelArgs(String message) {
  final names = <String>{};
  var depth = 0;
  for (var i = 0; i < message.length; i++) {
    final c = message[i];
    if (c == '{') {
      if (depth == 0) {
        final m = RegExp(r'\s*(\w+)').matchAsPrefix(message, i + 1);
        if (m != null) names.add(m.group(1)!);
      }
      depth++;
    } else if (c == '}') {
      depth--;
    }
  }
  return names;
}

List<String> check(Map<String, dynamic> template, Map<String, dynamic> other, String path) {
  bool isMessage(String k) => !k.startsWith('@');
  final problems = <String>[];
  for (final k in template.keys.where(isMessage)) {
    final t = template[k];
    final o = other[k];
    if (o == null) {
      problems.add('$path: missing translation: $k');
      continue;
    }
    if (t is! String || o is! String) continue;
    if (o.trim().isEmpty) problems.add('$path: empty translation: $k');
    if (o == t && !sameAsTemplate.contains(k)) problems.add('$path: untranslated (identical to the template): $k');
    if (_cjk.hasMatch(o) && !mayQuoteChinese.contains(k)) problems.add('$path: still contains Chinese: $k');
    final a = topLevelArgs(t);
    final b = topLevelArgs(o);
    if (a.length != b.length || !a.containsAll(b)) {
      problems.add('$path: placeholders differ: $k (template ${a.toList()..sort()}, here ${b.toList()..sort()})');
    }
  }
  for (final k in other.keys.where(isMessage)) {
    if (!template.containsKey(k)) problems.add('$path: unknown key (not in the template): $k');
  }
  return problems;
}

void main(List<String> args) {
  final template = jsonDecode(File(templatePath).readAsStringSync()) as Map<String, dynamic>;
  final problems = [for (final p in otherPaths) ...check(template, jsonDecode(File(p).readAsStringSync()) as Map<String, dynamic>, p)];
  if (problems.isNotEmpty) {
    stderr.writeln(problems.join('\n'));
    exit(1);
  }
  stdout.writeln('l10n OK (${template.keys.where((k) => !k.startsWith('@')).length} messages in ${otherPaths.length} other language(s))');
}

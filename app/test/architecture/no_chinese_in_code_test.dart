import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Text on screen comes from lib/l10n, so that the English interface has no Chinese in it: neither words nor punctuation
/// ("：", "（", "、", "「") written into the code. English messages are checked by tool/check_l10n.dart.

/// Generated code, and the demo's own data.
const _skipped = ['lib/l10n/gen/', 'lib/demo/'];

/// Code that reads Chinese (answers, names), and the page outside the app that picks its language itself.
const _readsChinese = {
  'lib/features/activities/question_quality.dart',
  'lib/features/clustering/answer_clusters.dart',
  'lib/features/live/word_cloud.dart',
  'lib/shared/apple/apple_sign_in.dart',
  'lib/shared/school_sso/browser_trip.dart',
};

final _chinese = RegExp('[\u3001-\u303f\u3400-\u9fff\uff01-\uff5e]');
final _comment = RegExp(r'(^|\s)//.*');

void main() {
  test('no Chinese is written into the code', () {
    final found = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.replaceAll(r'\', '/') case final path
            when path.endsWith('.dart') && !_skipped.any(path.startsWith) && !_readsChinese.contains(path))
          for (final (i, line) in f.readAsLinesSync().indexed)
            if (_chinese.hasMatch(line.replaceAll(_comment, ''))) '$path:${i + 1}: ${line.trim()}',
    ];
    expect(found, isEmpty, reason: 'Move it to lib/l10n:\n${found.join('\n')}');
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/l10n/gen/app_localizations_en.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';

void main() {
  final en = AppLocalizationsEn();

  test('English counts agree with their noun', () {
    expect(en.importConfirm(1), 'Import 1 student');
    expect(en.importConfirm(2), 'Import 2 students');
    expect(en.statsRoster(1), '1 student');
    expect(en.groupMemberCount(1), '1 member');
    expect(en.discReplyCount(1), '1 reply');
    expect(en.discReplyCount(3), '3 replies');
    expect(en.annAttachmentCount(1), '1 attachment');
    expect(en.examSubmitMissing(1), '1 item is still unanswered');
    expect(en.examSubmitMissing(4), '4 items are still unanswered');
    expect(en.gradingConflict(1), contains('1 grade was changed'));
    expect(en.examStatsPendingWindows(1), startsWith('1 student still has'));
    expect(en.examExtraIncluded(1), 'Includes 1 extra minute');
  });

  test('Chinese strings do not change with the count', () {
    final zh = AppLocalizationsZh();
    expect(zh.importConfirm(1), zh.importConfirm(2).replaceAll('2', '1'));
  });
}

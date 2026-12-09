import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unicou_app/core/l10n/date_text.dart';
import 'package:unicou_app/l10n/gen/app_localizations_en.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';

void main() {
  setUpAll(initializeDateFormatting);

  test('dates follow the UI language, not a fixed yyyy-MM-dd', () {
    final t = DateTime(2026, 12, 9, 7, 5);
    expect(dateText(AppLocalizationsZh(), t), '2026/12/9');
    expect(dateText(AppLocalizationsEn(), t), '12/9/2026');
    expect(dateTimeText(AppLocalizationsZh(), t), '2026/12/9 07:05');
    expect(dateTimeText(AppLocalizationsEn(), t), '12/9/2026 07:05');
  });
}

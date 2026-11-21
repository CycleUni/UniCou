import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/core/errors/error_code_mapper.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/pump.dart';

void main() {
  test('code → ARB key', () {
    expect(ErrorCodeMapper.arbKey('attendance.errClosed'), 'err_attendance_errClosed');
  });

  testWidgets('every backend code in the fixture has a non-generic zh message', (tester) async {
    late AppLocalizations l10n;
    await pumpApp(
      tester,
      Builder(
        builder: (c) {
          l10n = AppLocalizations.of(c);
          return const SizedBox();
        },
      ),
    );
    final codes =
        ((jsonDecode(File('test/fixtures/error-codes.json').readAsStringSync()) as Map<String, dynamic>)['codes'] as List<dynamic>).map(
          (c) => (c as Map<String, dynamic>)['code'] as String,
        );
    for (final code in codes) {
      expect(ErrorCodeMapper.message(l10n, code), isNot(l10n.errorGeneric), reason: code);
    }
    expect(ErrorCodeMapper.message(l10n, 'common.errSomethingNew'), l10n.errorGeneric);
    expect(ErrorCodeMapper.message(l10n, 'auth.errInvalidCredentials'), '帳號或密碼錯誤');
  });

  testWidgets('ErrorView shows the translated message and the request id', (tester) async {
    await pumpApp(
      tester,
      const ErrorView(
        error: AppError(code: 'live.errTimeUp', requestId: 'r-9'),
        describe: ErrorCodeMapper.describe,
      ),
    );
    expect(find.text('未於時限內送出'), findsOneWidget);
    expect(find.text('錯誤代碼：r-9'), findsOneWidget);
  });
}

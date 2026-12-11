import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/shared/forms/error_banner.dart';

import '../../helpers/pump.dart';

void main() {
  testWidgets('a platform restriction shows its public note, end and appeal contact next to the translated message', (tester) async {
    await pumpApp(
      tester,
      const Scaffold(
        body: ErrorBanner(
          error: AppError(
            code: 'auth.errAccountRestricted',
            status: 403,
            extra: {
              'kind': 'suspension',
              'reason_code': 'spam',
              'public_note': '請遵守使用規範',
              'expires_at': 1790000000000,
              'appeal_url': 'support@example.com',
            },
          ),
        ),
      ),
    );
    expect(find.text('這個帳號目前受到限制，暫時無法使用'), findsOneWidget);
    expect(find.text('說明：請遵守使用規範'), findsOneWidget);
    expect(find.textContaining('限制期限：'), findsOneWidget);
    expect(find.text('如要申訴，請聯絡：support@example.com'), findsOneWidget);
  });

  testWidgets('a restriction without details shows the message alone; other errors show no restriction lines', (tester) async {
    await pumpApp(
      tester,
      const Scaffold(
        body: ErrorBanner(
          error: AppError(code: 'auth.errAccountRestricted', status: 403, extra: {'public_note': null}),
        ),
      ),
    );
    expect(find.text('這個帳號目前受到限制，暫時無法使用'), findsOneWidget);
    expect(find.textContaining('說明：'), findsNothing);
    await pumpApp(
      tester,
      const Scaffold(
        body: ErrorBanner(error: AppError(code: 'auth.errAccountDisabled', status: 403)),
      ),
    );
    expect(find.textContaining('限制期限'), findsNothing);
  });
}

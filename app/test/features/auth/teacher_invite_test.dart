import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

/// SDD §22.114: a teacher invitation link fills in the application; the school approves it.

const _school = {'id': 's1', 'name': '示範大學'};

Map<String, dynamic> get _pending => {
  'status': 'pending',
  'application': {'id': 'a1', 'school': _school, 'status': 'pending', 'created_at': 1, 'updated_at': 1},
};

Map<String, dynamic> _student() => meJson(role: 'student', name: '林同學');

void main() {
  testWidgets('the link shows its school as invited and sends the application with the token', (tester) async {
    final sent = <Map<String, dynamic>>[];
    var me = _student();
    final api = await signedInApi({
      'POST /me/teacher-invite/open': (o) async {
        expect(bodyOf(o), {'token': 'tok'});
        return json({'school': _school, 'expires_at': 1});
      },
      'POST /me/teacher-application': (o) async {
        sent.add(bodyOf(o));
        me = {..._student(), 'teacher_application': _pending};
        return json(_pending, 201);
      },
    }, me: me);
    api.routes['GET /me'] = (o) async => json(me);
    await bootApp(tester, api, location: '/teacher-invite?key=tok');
    expect(find.text('示範大學'), findsOneWidget);
    expect(find.text('受邀'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.tap(find.byKey(const ValueKey('teacher-invite-submit')));
    await tester.pumpAndSettle();
    expect(sent, [
      {'school_id': 's1', 'invite': 'tok'},
    ]);
    expect(find.byKey(const ValueKey('teacher-apply-pending')), findsOneWidget);
  });

  testWidgets('a link that cannot be used says why, with nothing to send', (tester) async {
    for (final (status, code, text) in [
      (404, 'users.errTeacherInviteInvalid', '此邀請連結無效，可能已結束或過期'),
      (409, 'users.errTeacherInviteOtherSchool', '你的學校帳號屬於另一所學校，無法使用此邀請'),
    ]) {
      final api = await signedInApi({'POST /me/teacher-invite/open': (o) async => FakeResponse.error(status, code)}, me: _student());
      await bootApp(tester, api, location: '/teacher-invite?key=$code');
      expect(find.text(text), findsOneWidget);
      expect(find.byKey(const ValueKey('teacher-invite-submit')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });
}

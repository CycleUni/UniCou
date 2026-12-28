import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('sample course button and banner use graduation-cap and info icons instead of sparkles', (tester) async {
    final emptyApi = await signedInApi({...courseRoutes()});
    await bootApp(tester, emptyApi, location: '/courses', size: const Size(800, 1200));
    final button = find.byKey(const ValueKey('create-sample-course'));
    expect(button, findsOneWidget);
    expect(find.descendant(of: button, matching: find.byIcon(AppIcons.graduationCap)), findsOneWidget);
    expect(find.byIcon(AppIcons.sparkles), findsNothing);
    await tester.pumpWidget(const SizedBox());

    final sampleApi = await signedInApi({
      ...activityRoutes(),
      'GET /courses/c1': (o) async => json({...courseDetail(), 'is_sample': true}),
    });
    await bootApp(tester, sampleApi, location: '/courses/c1/activities', size: const Size(800, 1200));
    final banner = find.byKey(const ValueKey('sample-banner'));
    expect(banner, findsOneWidget);
    expect(find.descendant(of: banner, matching: find.byIcon(AppIcons.info)), findsOneWidget);
    expect(find.byIcon(AppIcons.sparkles), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}

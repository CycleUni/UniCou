@Tags(['golden'])
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/courses/course_list_page.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

final _list = [courseSummary('c1', '微積分'), courseSummary('c2', '線性代數', role: 'ta'), courseSummary('c3', '普通物理', semester: null)];

void main() {
  for (final MapEntry(key: name, value: width) in goldenWidths.entries) {
    testWidgets('golden: data $name', (tester) async {
      final api = await signedInApi(courseRoutes(list: _list));
      await bootApp(tester, api, location: '/courses', size: Size(width, 800));
      await expectLater(find.byType(CourseListPage), matchesGoldenFile('goldens/course_list_data_$name.png'));
    });
  }

  testWidgets('golden: loading compact', (tester) async {
    final pending = Completer<FakeResponse>();
    final api = await signedInApi({'GET /courses': (o) => pending.future});
    await bootApp(tester, api, location: '/courses');
    await expectLater(find.byType(CourseListPage), matchesGoldenFile('goldens/course_list_loading_compact.png'));
    pending.complete(json({'results': <Object>[]}));
    await tester.pumpAndSettle();
  });

  testWidgets('golden: empty compact (teacher)', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses');
    await expectLater(find.byType(CourseListPage), matchesGoldenFile('goldens/course_list_empty_compact.png'));
  });

  testWidgets('golden: error compact', (tester) async {
    final api = await signedInApi({'GET /courses': (o) async => FakeResponse.error(500, 'common.errInternal')});
    await bootApp(tester, api, location: '/courses');
    await expectLater(find.byType(CourseListPage), matchesGoldenFile('goldens/course_list_error_compact.png'));
  });
}

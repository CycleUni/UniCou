import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/platform/safe_launch.dart';

void main() {
  test('only https, seb, sebs and webcal links launch', () {
    for (final u in ['https://x.test/a', 'HTTPS://x.test', 'seb://x.test/c.seb', 'sebs://x.test/c.seb', 'webcal://x.test/f.ics']) {
      expect(allowedUri(u), isNotNull, reason: u);
    }
    for (final u in [
      'javascript:alert(1)',
      'file:///etc/passwd',
      'intent://x#Intent;end',
      'http://x.test',
      'ms-edu-secureassessment:x',
      '/relative',
      '',
      'data:text/html,hi',
    ]) {
      expect(allowedUri(u), isNull, reason: u);
    }
  });

  test('Take a Test also allows its own scheme', () {
    expect(allowedUri('ms-edu-secureassessment:https://x.test?a=1', schemes: takeATestLaunchSchemes), isNotNull);
    expect(allowedUri('javascript:alert(1)', schemes: takeATestLaunchSchemes), isNull);
  });

  test('a disallowed link is refused without launching', () async {
    expect(await launchAllowed('javascript:alert(1)'), isFalse);
  });
}

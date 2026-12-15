import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/seb/seb_repository.dart';

void main() {
  group('SebSettings', () {
    test('reads the settings the API sends', () {
      final s = SebSettings.fromJson({
        'mode': 'required',
        'verify': 'either',
        'bek': ['a' * 64],
        'options': {
          'allow_quit': false,
          'allowed_hosts': ['accounts.google.com'],
          'view_mode': 'fullscreen',
          'use_template_as_is': true,
        },
        'has_quit_password': true,
        'template': {'present': true, 'start_url': null},
        'config_key': 'b' * 64,
        'start_url': 'https://x.edu/courses/c/activities/a',
        'exempt': [
          {'user_id': 'u1', 'display_name': 'Ann'},
        ],
      });
      expect(s.mode, SebMode.required);
      expect(s.verify, SebVerify.either);
      expect(s.verify.needsBek, isTrue);
      expect(s.bek, ['a' * 64]);
      expect(s.options.allowQuit, isFalse);
      expect(s.options.allowSpellcheck, isNull);
      expect(s.options.allowedHosts, ['accounts.google.com']);
      expect(s.options.fullscreen, isTrue);
      expect(s.options.useTemplateAsIs, isTrue);
      expect(s.hasQuitPassword, isTrue);
      expect(s.templatePresent, isTrue);
      expect(s.exempt.single.displayName, 'Ann');
    });

    test('an unknown mode or verification falls back to the safe default', () {
      final s = SebSettings.fromJson({'mode': 'strange', 'verify': 'strange'});
      expect(s.mode, SebMode.off);
      expect(s.verify, SebVerify.configKey);
      expect(s.verify.needsBek, isFalse);
    });
  });

  group('SebSettingsInput', () {
    test('leaves out the options that are not set, so the template or SEB decides', () {
      const input = SebSettingsInput(mode: SebMode.record, verify: SebVerify.configKey, bek: [], options: SebOptions(showTaskbar: false));
      final body = input.toJson();
      expect(body['options'], {'show_taskbar': false});
      expect(body.containsKey('quit_password'), isFalse);
    });

    test('quit password: absent keeps it, empty removes it, text sets it', () {
      Map<String, dynamic> body(String? p) => SebSettingsInput(
        mode: SebMode.required,
        verify: SebVerify.configKey,
        bek: const [],
        options: const SebOptions(),
        quitPassword: p,
      ).toJson();
      expect(body(null).containsKey('quit_password'), isFalse);
      expect(body('')['quit_password'], isNull);
      expect(body('').containsKey('quit_password'), isTrue);
      expect(body('letmeout')['quit_password'], 'letmeout');
    });
  });

  test('the classroom network allowlist and the one-time nonce go both ways, off by default', () {
    final s = SebSettings.fromJson({
      'strict_nonce': true,
      'ip_allow': ['10.0.0.0/8', '2001:db8::/32'],
    });
    expect(s.strictNonce, isTrue);
    expect(s.ipAllow, ['10.0.0.0/8', '2001:db8::/32']);
    expect(SebSettings.fromJson(const {}).strictNonce, isFalse);
    const base = SebSettingsInput(mode: SebMode.required, verify: SebVerify.configKey, bek: [], options: SebOptions());
    expect(base.toJson(), containsPair('strict_nonce', false));
    expect(base.toJson(), containsPair('ip_allow', <String>[]));
    final on = const SebSettingsInput(
      mode: SebMode.required,
      verify: SebVerify.configKey,
      bek: [],
      options: SebOptions(),
      strictNonce: true,
      ipAllow: ['10.0.0.0/8'],
    ).toJson();
    expect(on['strict_nonce'], isTrue);
    expect(on['ip_allow'], ['10.0.0.0/8']);
  });

  test('SebStatus says why not and whether the exam wants a nonce', () {
    final s = SebStatus.fromJson({'mode': 'required', 'required': true, 'satisfied': false, 'reason': 'seb.network', 'strict_nonce': true});
    expect(s.reason, 'seb.network');
    expect(s.strictNonce, isTrue);
    expect(SebStatus.fromJson(const {}).reason, isNull);
  });

  test('SebStatus tells whether the request satisfies the setting', () {
    final s = SebStatus.fromJson({'mode': 'required', 'required': true, 'exempt': false, 'satisfied': false});
    expect(s.required, isTrue);
    expect(s.satisfied, isFalse);
  });

  test('SebStatus reads which ways in the exam offers', () {
    final s = SebStatus.fromJson({
      'mode': 'required',
      'required': true,
      'exempt': false,
      'satisfied': false,
      'methods': {'seb': false, 'take_a_test': true},
    });
    expect(s.sebAvailable, isFalse);
    expect(s.tatAvailable, isTrue);
  });

  test('TatSettings goes to the API as the take_a_test object', () {
    final body = SebSettingsInput(
      mode: SebMode.off,
      verify: SebVerify.configKey,
      bek: const [],
      options: const SebOptions(),
      tat: const TatSettings(mode: SebMode.required, enforceLockdown: true, printing: true),
    ).toJson();
    final tat = body['take_a_test'] as Map<String, dynamic>;
    expect(tat['mode'], 'required');
    expect(tat['printing'], isTrue);
  });

  test('application lists go to the API only when they have entries', () {
    final o = SebOptions.fromJson({
      'prohibited_processes': ['TeamViewer.exe'],
      'permitted_processes': ['calc.exe'],
    });
    expect(o.toJson(), {
      'prohibited_processes': ['TeamViewer.exe'],
      'permitted_processes': ['calc.exe'],
    });
    expect(const SebOptions().toJson().containsKey('prohibited_processes'), isFalse);
  });

  test('BrowserChecks reads the API and goes back to it', () {
    final b = BrowserChecks.fromJson({'enabled': true, 'tab_switch': true, 'fullscreen': true, 'clipboard': false, 'context_menu': true});
    expect(b.enabled, isTrue);
    expect(b.clipboard, isFalse);
    expect(b.copyWith(clipboard: true).toJson(), {
      'enabled': true,
      'tab_switch': true,
      'fullscreen': true,
      'clipboard': true,
      'context_menu': true,
    });
    expect(BrowserChecks.fromJson(const {}).enabled, isFalse);
    expect(
      SebStatus.fromJson({
        'browser_checks': {'enabled': true},
      }).browser.enabled,
      isTrue,
    );
  });

  test('SebEvent reads a blocked attempt', () {
    final e = SebEvent.fromJson({
      'id': 'e1',
      'user_id': 'u1',
      'display_name': 'Ann',
      'reason': 'seb.invalid',
      'enforced': true,
      'at': 1700000000000,
    });
    expect(e.reason, 'seb.invalid');
    expect(e.enforced, isTrue);
    expect(e.at.millisecondsSinceEpoch, 1700000000000);
  });
}

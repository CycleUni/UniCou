import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/shared/auth/passkeys.dart';

/// Stands in for the browser's or the system's passkey sheet.
class FakePasskeys extends PasskeyDevice {
  FakePasskeys({this.here = true, this.answer = const {'id': 'cred'}, this.error});

  /// Whether this device can at all.
  final bool here;

  /// What the sheet answers; null = the person closed it.
  Map<String, dynamic>? answer;

  /// Thrown instead, as its code ([PasskeyDevice.unavailable] / [PasskeyDevice.exists]).
  String? error;

  /// Every ceremony asked for: `create` / `get` and its options.
  final asked = <(String, Map<String, dynamic>)>[];

  /// What [available] was asked with.
  bool? shared;

  @override
  Future<bool> available({required bool shared}) async {
    this.shared = shared;
    return here;
  }

  @override
  Future<Map<String, dynamic>?> create(Map<String, dynamic> options) => _ask('create', options);

  @override
  Future<Map<String, dynamic>?> get(Map<String, dynamic> options) => _ask('get', options);

  Future<Map<String, dynamic>?> _ask(String kind, Map<String, dynamic> options) async {
    asked.add((kind, options));
    final code = error;
    if (code != null) throw AppError(code: code);
    return answer;
  }
}

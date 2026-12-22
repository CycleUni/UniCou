import 'package:material_ui/material_ui.dart';

/// D51 form validation timing, shared by the main forms (course, assignment, announcement,
/// discussion topic): no local error is shown while the form is first being filled in. The first
/// submit attempt validates every field and shows its error; from then on each field revalidates
/// as it is edited, so a corrected field clears its error at once. Server field errors
/// (`common.errValidation`) are not gated by this: they only exist after a submit.
///
/// Usage: hold one per form, call [attempt] in the submit handler with the form's validity, and
/// pass local errors through [show] when building fields. Rebuild on edit (setState in onChanged)
/// so a corrected field clears.
class UFormValidation extends ChangeNotifier {
  bool _attempted = false;

  /// Whether a submit has been attempted (errors are visible from then on).
  bool get attempted => _attempted;

  /// Records a submit attempt; returns [valid] so the handler can stop when it is false.
  bool attempt(bool valid) {
    if (!_attempted) {
      _attempted = true;
      notifyListeners();
    }
    return valid;
  }

  /// [error] once a submit has been attempted, else null (nothing shown while first filling in).
  String? show(String? error) => _attempted ? error : null;

  /// Back to the untouched state (for example after reloading the form from the server).
  void reset() {
    if (!_attempted) return;
    _attempted = false;
    notifyListeners();
  }
}

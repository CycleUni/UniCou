import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'browser_leave_guard.dart';
import 'button.dart';
import 'dialog.dart';

/// Leaving a form with unsaved edits asks first (D5): the shared form of the activity editor's
/// `PopScope`, for every editor that used to lose its edits on a stray back press.
///
/// [isDirty] is read again on every build, so it can compare the form against the copy it was
/// opened on. Typing in a text field does not rebuild the page, so pass those controllers as
/// [listenable] (merged) and the guard re-checks on every keystroke. Switches and pickers already
/// rebuild through `setState` and need no listenable.
///
/// Only pops that go through `maybePop` (the back button, the system back gesture) are held;
/// a direct `Navigator.pop` / `context.pop` bypasses `PopScope`, so a page with its own back
/// button must call `maybePop` (or [confirmDiscard]) instead. When the teacher confirms, the
/// route pops with [popResult].
class UnsavedGuard extends StatelessWidget {
  const UnsavedGuard({
    super.key,
    required this.isDirty,
    required this.child,
    this.listenable,
    this.title,
    this.message,
    this.discardLabel,
    this.popResult,
  });

  /// Whether the form differs from the last loaded or saved copy.
  final bool Function() isDirty;

  /// Text controllers (or anything else) whose changes should re-check [isDirty].
  final Listenable? listenable;

  final Widget child;

  /// Dialog wording; the defaults are the generic unsaved-changes text.
  final String? title;
  final String? message;
  final String? discardLabel;

  /// What the route pops with once discarding is confirmed (e.g. `false` for "nothing imported").
  final Object? popResult;

  /// The discard dialog on its own, for leave paths that are not a pop: a page-nav strip
  /// (`beforeLeave`), a reload button, switching the kind of a new activity. Resolves to true
  /// only on the discard button.
  static Future<bool> confirmDiscard(BuildContext context, {String? title, String? message, String? discardLabel}) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showUDialog<bool>(
      context: context,
      builder: (context) => UDialog(
        title: Text(title ?? l10n.actUnsavedTitle),
        content: Text(message ?? l10n.unsavedChangesMessage),
        actions: [
          UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
          UButton(
            key: const ValueKey('unsaved-discard'),
            variant: UButtonVariant.danger,
            onPressed: () => Navigator.of(context).pop(true),
            label: Text(discardLabel ?? l10n.actDiscard),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final listenable = this.listenable;
    if (listenable == null) return _scope(context, child);
    return ListenableBuilder(listenable: listenable, child: child, builder: (context, child) => _scope(context, child!));
  }

  Widget _scope(BuildContext context, Widget child) => PopScope(
    canPop: !isDirty(),
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      if (await confirmDiscard(context, title: title, message: message, discardLabel: discardLabel) && context.mounted) {
        Navigator.of(context).pop(popResult);
      }
    },
    child: BrowserLeaveGuard(
      isDirty: isDirty,
      confirm: () => confirmDiscard(context, title: title, message: message, discardLabel: discardLabel),
      child: child,
    ),
  );
}

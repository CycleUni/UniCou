import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../ui/surfaces.dart';

/// Why a list or page has nothing to show (D22). The kind decides the icon disc's color and the default
/// icon, so the four states read differently at a glance and never share one gray inbox:
///
/// * [empty] — nothing exists yet. Where the viewer may create the first item, the caller passes that
///   create button as [EmptyView.action]; where they may not, [EmptyView.hint] says what will appear.
/// * [noPermission] — the content exists (or the page does) but this viewer may not see or use it. Never
///   pair it with a create button; the hint explains who can grant access or when it opens.
/// * [ended] — the thing ran and finished, or nothing is due right now. A next-step button (history,
///   results) may still belong here.
/// * [error] — loading failed. Pair it with a retry action; most load failures should use ErrorView,
///   which already carries the retry and the sign-in path.
/// * [notFound] — the named item does not exist (deleted, or a stale link). Pair it with a way back.
enum EmptyKind { empty, noPermission, ended, error, notFound }

/// The shared empty state: an icon in a tinted disc, one declarative [message], an optional [hint] with
/// the next step, and an optional [action] button under it.
class EmptyView extends StatelessWidget {
  const EmptyView({super.key, required this.message, this.icon, this.kind = EmptyKind.empty, this.hint, this.action});

  final String message;

  /// Defaults to the [kind]'s icon (inbox / lock / circle-check / alert / search-x).
  final IconData? icon;
  final EmptyKind kind;

  /// The next step, in one formal sentence: what will appear here, or who to contact. Shown under
  /// [message] in muted text; this is where a student empty state gives its guidance instead of a button.
  final String? hint;
  final Widget? action;

  IconData get _icon =>
      icon ??
      switch (kind) {
        EmptyKind.empty => AppIcons.inbox,
        EmptyKind.noPermission => AppIcons.lock,
        EmptyKind.ended => AppIcons.circleCheck,
        EmptyKind.error => AppIcons.circleAlert,
        EmptyKind.notFound => AppIcons.searchX,
      };

  (Color, Color) _disc(AppColors c) => switch (kind) {
    EmptyKind.empty => (c.accentSoft, c.accentInk),
    EmptyKind.noPermission => (c.warningContainer, c.onWarningContainer),
    EmptyKind.ended => (c.successContainer, c.onSuccessContainer),
    EmptyKind.error => (c.dangerContainer, c.onDangerContainer),
    EmptyKind.notFound => (c.infoContainer, c.onInfoContainer),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final (disc, onDisc) = _disc(c);
    return Center(
      child: UFitScroll(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(color: disc, shape: BoxShape.circle),
                  child: Icon(_icon, size: 36, color: onDisc),
                ),
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
              ),
              if (hint != null) ...[
                const SizedBox(height: 6),
                Text(
                  hint!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
                ),
              ],
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      ),
    );
  }
}
